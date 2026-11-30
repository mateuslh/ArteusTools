import Foundation

/// Uma fonte de dados de uso de tokens (uma CLI de IA).
/// Para adicionar suporte a outra ferramenta, crie um provedor e registre-o
/// em `TokenUsageService.providers`.
protocol UsageProvider {
    var name: String { get }
    func collect() -> [UsageRecord]
    /// Cotas reportadas pela CLI (ex.: janelas de 5h/semanal do Codex).
    func rateWindows() -> [RateWindow]
}

extension UsageProvider {
    func rateWindows() -> [RateWindow] { [] }
}

// MARK: - Utilidades comuns

private let isoParser: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()
private let isoParserPlain = ISO8601DateFormatter()

private func parseDate(_ s: String?) -> Date? {
    guard let s, !s.isEmpty else { return nil }
    return isoParser.date(from: s) ?? isoParserPlain.date(from: s)
}

private func homeDir(_ path: String) -> URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(path)
}

private func jsonlFiles(in root: URL) -> [URL] {
    let fm = FileManager.default
    guard let e = fm.enumerator(
        at: root,
        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
        options: [.skipsHiddenFiles, .skipsPackageDescendants],
        errorHandler: { url, error in
            TokenUsageDiagnostics.log("enum error path=\(url.path) error=\(error.localizedDescription)")
            return true
        }
    ) else {
        TokenUsageDiagnostics.log("enum unavailable root=\(root.path)")
        return []
    }
    var out: [URL] = []
    for case let url as URL in e where url.pathExtension == "jsonl" {
        out.append(url)
    }
    TokenUsageDiagnostics.log("enum done root=\(root.path) files=\(out.count)")
    return out
}

/// Processa somente um arquivo por vez. O retorno do callback indica JSON válido.
private func readJSONLLines(file: URL, body: (Substring) -> Bool) {
    let started = ContinuousClock.now
    let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
    TokenUsageDiagnostics.log("file begin path=\(file.path) bytes=\(bytes)")
    do {
        let content = try String(contentsOf: file, encoding: .utf8)
        var lines = 0
        var malformed = 0
        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            lines += 1
            if !body(line) { malformed += 1 }
        }
        TokenUsageDiagnostics.log("file done path=\(file.path) bytes=\(bytes) lines=\(lines) malformed=\(malformed) elapsed=\(TokenUsageDiagnostics.elapsed(since: started))")
    } catch {
        TokenUsageDiagnostics.log("file read error path=\(file.path) bytes=\(bytes) error=\(error.localizedDescription) elapsed=\(TokenUsageDiagnostics.elapsed(since: started))")
    }
}

private func intVal(_ any: Any?) -> Int {
    if let i = any as? Int { return i }
    if let d = any as? Double { return Int(d) }
    return 0
}

// MARK: - Claude Code

/// Lê `~/.claude/projects/**/*.jsonl` (mensagens de assistant com `message.usage`).
struct ClaudeCodeProvider: UsageProvider {
    let name = "Claude Code"

    func collect() -> [UsageRecord] {
        var records: [UsageRecord] = []
        var seen = Set<String>()

        for file in jsonlFiles(in: homeDir(".claude/projects")) {
            let before = records.count
            readJSONLLines(file: file) { line in
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { return false }
                guard
                      (obj["type"] as? String) == "assistant",
                      let message = obj["message"] as? [String: Any],
                      let usage = message["usage"] as? [String: Any]
                else { return true }

                if let uuid = obj["uuid"] as? String {
                    if seen.contains(uuid) { return true }
                    seen.insert(uuid)
                }

                let model = (message["model"] as? String) ?? "desconhecido"
                let input = intVal(usage["input_tokens"])
                let output = intVal(usage["output_tokens"])
                let cacheCreation = intVal(usage["cache_creation_input_tokens"])
                let cacheRead = intVal(usage["cache_read_input_tokens"])
                let ts = obj["timestamp"] as? String
                let day = String((ts ?? "").prefix(10))
                let project = (obj["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "—"
                let cost = Pricing.cost(model: model, input: input, output: output,
                                        cacheCreation: cacheCreation, cacheRead: cacheRead)

                records.append(UsageRecord(provider: name, model: model, day: day,
                                           timestamp: parseDate(ts), project: project,
                                           input: input, output: output,
                                           cacheCreation: cacheCreation, cacheRead: cacheRead, cost: cost))
                return true
            }
            TokenUsageDiagnostics.log("file records provider=\(name) path=\(file.path) added=\(records.count - before)")
        }
        return records
    }
}

// MARK: - Codex

/// Lê `~/.codex/sessions/**/*.jsonl` (eventos `token_count` com `last_token_usage`).
/// O modelo e o projeto vêm do `turn_context` mais recente no arquivo.
struct CodexProvider: UsageProvider {
    let name = "Codex"

    func collect() -> [UsageRecord] {
        var records: [UsageRecord] = []

        for file in jsonlFiles(in: homeDir(".codex/sessions")) {
            var currentModel = "gpt (desconhecido)"
            var currentProject = "—"
            let before = records.count
            readJSONLLines(file: file) { line in
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { return false }
                let type = obj["type"] as? String
                let payload = obj["payload"] as? [String: Any]

                // Acompanha o contexto atual (modelo/projeto) conforme aparece.
                if type == "turn_context", let p = payload {
                    if let m = p["model"] as? String { currentModel = m }
                    if let cwd = p["cwd"] as? String, !cwd.isEmpty {
                        currentProject = URL(fileURLWithPath: cwd).lastPathComponent
                    }
                } else if type == "session_meta", let p = payload {
                    if let m = p["model"] as? String { currentModel = m }
                    if let cwd = p["cwd"] as? String, !cwd.isEmpty {
                        currentProject = URL(fileURLWithPath: cwd).lastPathComponent
                    }
                }

                // Evento de contagem de tokens: usa o incremento (last_token_usage).
                guard type == "event_msg",
                      let p = payload,
                      (p["type"] as? String) == "token_count",
                      let info = p["info"] as? [String: Any],
                      let last = info["last_token_usage"] as? [String: Any]
                else { return true }

                let totalInput = intVal(last["input_tokens"])
                let cached = intVal(last["cached_input_tokens"])
                let input = max(0, totalInput - cached)     // input não cacheado
                let output = intVal(last["output_tokens"])  // já inclui reasoning
                let ts = obj["timestamp"] as? String
                let day = String((ts ?? "").prefix(10))
                let cost = Pricing.cost(model: currentModel, input: input, output: output,
                                        cacheCreation: 0, cacheRead: cached)

                records.append(UsageRecord(provider: name, model: currentModel, day: day,
                                           timestamp: parseDate(ts), project: currentProject,
                                           input: input, output: output,
                                           cacheCreation: 0, cacheRead: cached, cost: cost))
                return true
            }
            TokenUsageDiagnostics.log("file records provider=\(name) path=\(file.path) added=\(records.count - before)")
        }
        return records
    }

    /// Extrai as janelas de cota do evento `token_count` mais recente.
    func rateWindows() -> [RateWindow] {
        var latest: (date: Date, limits: [String: Any])?

        for file in jsonlFiles(in: homeDir(".codex/sessions")) {
            readJSONLLines(file: file) { line in
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { return false }
                guard
                      (obj["type"] as? String) == "event_msg",
                      let p = obj["payload"] as? [String: Any],
                      (p["type"] as? String) == "token_count",
                      let limits = p["rate_limits"] as? [String: Any],
                      let date = parseDate(obj["timestamp"] as? String)
                else { return true }
                if latest == nil || date > latest!.date { latest = (date, limits) }
                return true
            }
        }

        guard let limits = latest?.limits else { return [] }
        var windows: [RateWindow] = []
        for key in ["primary", "secondary"] {
            guard let w = limits[key] as? [String: Any],
                  let used = w["used_percent"] as? Double else { continue }
            let minutes = (w["window_minutes"] as? Int) ?? Int((w["window_minutes"] as? Double) ?? 0)
            let resetsAt = (w["resets_at"] as? Double).map { Date(timeIntervalSince1970: $0) }
                ?? (w["resets_at"] as? Int).map { Date(timeIntervalSince1970: Double($0)) }
            windows.append(RateWindow(provider: name, label: windowLabel(minutes),
                                      usedPercent: used, resetsAt: resetsAt))
        }
        return windows
    }

    private func windowLabel(_ minutes: Int) -> String {
        switch minutes {
        case 0..<120: return "\(minutes / 60)h"
        case 120..<1440: return "\(minutes / 60) horas"
        case 1440..<10080: return "\(minutes / 1440) dias"
        default: return "Semana"
        }
    }
}
