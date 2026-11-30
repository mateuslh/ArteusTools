import Foundation

/// Publica um resumo (tokens + energia) num JSON no iCloud Drive, para o iPhone
/// ler via um widget do Scriptable.
enum SnapshotPublisher {
    static let exportKey = "phone.export.enabled"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: exportKey) }

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Arteus Tools",
                                    isDirectory: true)
    }
    static var jsonURL: URL { folder.appendingPathComponent("usage.json") }

    struct UsageSnapshot: Codable {
        var updatedAt: String
        var tokens: Tokens
        var windows: [Window]
        var limits: [Limit]
        var power: Power
        struct Tokens: Codable {
            var cost: Double
            var tokens: Int
            var messages: Int
            var providers: [Prov]
        }
        struct Prov: Codable { var name: String; var cost: Double }
        struct Window: Codable { var label: String; var cost: Double; var tokens: Int }
        struct Limit: Codable {
            var label: String
            var usedPercent: Double
            var remainingPercent: Double
            var resetsAt: String?
        }
        struct Power: Codable {
            var batteryLevel: String
            var batteryState: String
            var sleepBattery: Int
            var sleepAC: Int
            var neverSleeps: Bool
        }
    }

    @discardableResult
    static func publish(report: TokenUsageReport) -> Bool {
        let power = try? PMSetManager.readCurrent()
        let sys = SystemInfoService.snapshot()

        let iso = ISO8601DateFormatter()
        let snap = UsageSnapshot(
            updatedAt: iso.string(from: Date()),
            tokens: .init(
                cost: report.overall.cost,
                tokens: report.overall.totalTokens,
                messages: report.overall.messages,
                providers: report.byProvider.map { .init(name: $0.label, cost: $0.totals.cost) }
            ),
            windows: report.windows.map {
                .init(label: $0.label, cost: $0.totals.cost, tokens: $0.totals.totalTokens)
            },
            limits: report.rateWindows.map {
                .init(label: "\($0.provider) · \($0.label)",
                      usedPercent: $0.usedPercent,
                      remainingPercent: $0.remainingPercent,
                      resetsAt: $0.resetsAt.map { iso.string(from: $0) })
            },
            power: .init(
                batteryLevel: sys.batteryLevel,
                batteryState: sys.batteryState,
                sleepBattery: power?.battery.sleep ?? 0,
                sleepAC: power?.ac.sleep ?? 0,
                neverSleeps: (power?.battery.sleep == 0 && power?.ac.sleep == 0)
            )
        )

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(snap)
            try data.write(to: jsonURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func publishIfEnabled(report: TokenUsageReport) {
        guard isEnabled else { return }
        _ = publish(report: report)
    }

    /// Script pronto para colar no app Scriptable (iPhone) — vira um widget nativo.
    static let scriptableScript = #"""
    // Arteus Tools — widget de uso (Scriptable)
    // Pré-requisito: em Scriptable, crie um "File Bookmark" chamado "arteus-usage"
    // apontando para: iCloud Drive / Arteus Tools / usage.json
    const fm = FileManager.iCloud()
    let data
    try {
      const path = fm.bookmarkedPath("arteus-usage")
      if (fm.isFileStoredIniCloud(path)) await fm.downloadFileFromiCloud(path)
      data = JSON.parse(fm.readString(path))
    } catch (e) {
      const w = new ListWidget()
      w.addText("Arteus: configure o bookmark 'arteus-usage'").textColor = Color.white()
      Script.setWidget(w); w.presentSmall(); Script.complete()
      return
    }

    const money = (v) => "US$ " + (v >= 1000 ? v.toFixed(0) : v.toFixed(2))
    const toks = (n) => n >= 1e9 ? (n/1e9).toFixed(2)+"B" : n >= 1e6 ? (n/1e6).toFixed(1)+"M" : n >= 1e3 ? (n/1e3).toFixed(1)+"K" : ""+n

    const pick = (label) => (data.windows || []).find(w => w.label === label)
    const barColor = (used) => used >= 90 ? new Color("#ff453a") : used >= 70 ? new Color("#ff9f0a") : new Color("#32d74b")

    const w = new ListWidget()
    w.backgroundColor = new Color("#1c1c1e")
    const title = w.addText("Limites & uso de IA")
    title.font = Font.mediumSystemFont(11); title.textColor = new Color("#8e8e93")
    w.addSpacer(4)

    // Cotas (quanto ainda posso usar)
    for (const lim of (data.limits || []).slice(0,2)) {
      const r = w.addText(lim.label + "  " + Math.round(lim.remainingPercent) + "% livre")
      r.font = Font.semiboldSystemFont(11); r.textColor = barColor(lim.usedPercent)
    }
    if ((data.limits || []).length === 0) {
      const c = w.addText(money(data.tokens.cost))
      c.font = Font.boldSystemFont(24); c.textColor = Color.white()
    }
    w.addSpacer(6)

    // O que já usei nas janelas
    const wk = pick("7 dias"), mo = pick("Este mês")
    if (wk) { const t = w.addText("Semana: " + money(wk.cost) + " · " + toks(wk.tokens)); t.font = Font.systemFont(11); t.textColor = new Color("#c7c7cc") }
    if (mo) { const t = w.addText("Mês: " + money(mo.cost) + " · " + toks(mo.tokens)); t.font = Font.systemFont(11); t.textColor = new Color("#c7c7cc") }
    w.addSpacer(4)

    const bat = w.addText("🔋 " + data.power.batteryLevel + " · " + (data.power.neverSleeps ? "nunca dorme" : "dorme"))
    bat.font = Font.systemFont(10); bat.textColor = new Color("#8e8e93")
    Script.setWidget(w)
    w.presentSmall()
    Script.complete()
    """#
}
