import Foundation
import SwiftUI

enum IGImportError: LocalizedError {
    case noData(String)
    case unzipFailed(String)
    case duplicate(String)
    case missingList(String)
    case invalidData(String)

    var errorDescription: String? {
        switch self {
        case .noData(let name):
            return "\(name): nenhum followers_*.json ou following.json encontrado. Peça o export do Instagram em formato JSON."
        case .unzipFailed(let name):
            return "\(name): não foi possível descompactar o arquivo."
        case .duplicate(let name):
            return "\(name): esse export já foi importado (mesmas listas e mesma data)."
        case .missingList(let name):
            return "\(name): a lista selecionada não está neste export. Escolha outro arquivo ou altere o que deseja importar."
        case .invalidData(let name):
            return "\(name): JSON inválido ou formato de lista não reconhecido. Exporte novamente em formato JSON."
        }
    }
}

/// Guarda os snapshots em disco e calcula o histórico.
@MainActor
final class InstagramStore: ObservableObject {
    @Published private(set) var snapshots: [IGSnapshot] = [] {
        didSet { insights = IGInsights(snapshots: snapshots) }
    }
    @Published private(set) var insights = IGInsights(snapshots: [])
    @Published var lastMessage: String?
    @Published var lastErrors: [String] = []
    @Published var isImporting = false

    private let fileURL: URL

    init(dataFolder: URL? = nil) {
        let base = dataFolder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ArteusTools/InstagramTracker", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("snapshots.json")
        load()
    }

    var dataFolder: URL { fileURL.deletingLastPathComponent() }

    // MARK: - Derivados

    /// Snapshots em ordem cronológica.
    var ordered: [IGSnapshot] { insights.ordered }
    var latest: IGSnapshot? { insights.latest }
    var previousOfLatest: IGSnapshot? { insights.previous }

    /// Mudanças, da mais recente para a mais antiga.
    var changes: [IGChange] { insights.changes }

    // MARK: - Persistência

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        snapshots = (try? dec.decode([IGSnapshot].self, from: data)) ?? []
        insights = IGInsights(snapshots: snapshots)
    }

    @discardableResult
    private func save() -> Bool {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try enc.encode(snapshots)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            lastErrors.append("Não foi possível salvar o histórico: \(error.localizedDescription)")
            return false
        }
    }

    func delete(_ snapshot: IGSnapshot) {
        snapshots.removeAll { $0.id == snapshot.id }
        save()
    }

    func updateDate(_ snapshot: IGSnapshot, to date: Date) {
        guard let i = snapshots.firstIndex(where: { $0.id == snapshot.id }) else { return }
        snapshots[i].date = date
        save()
    }

    // MARK: - Importação

    /// Importa vários itens (zips, pastas ou JSONs soltos). JSONs soltos soltos juntos
    /// viram um único snapshot.
    func importItems(_ urls: [URL], options: IGImportOptions = .init()) {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        lastErrors = []
        lastMessage = nil

        Task {
            let preview = await Self.prepareItems(urls, options: options)
            lastErrors = preview.errors
            finishImport(preview.snapshots.map { .success(options.applying(to: $0)) }, skipDuplicates: options.skipDuplicates)
        }
    }

    /// Apenas lê e valida: a prévia só entra no histórico após a confirmação no modal.
    nonisolated static func prepareItems(_ urls: [URL], options: IGImportOptions) async -> IGImportPreview {
        await Task.detached(priority: .userInitiated) {
            // Arquivos vindos do seletor (iOS/sandbox) precisam de acesso com escopo de segurança.
            let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
            var results: [Result<IGSnapshot, Error>] = []
            let looseJSONs = urls.filter { $0.pathExtension.lowercased() == "json" }
            let others = urls.filter { $0.pathExtension.lowercased() != "json" }

            for url in others {
                results.append(Result { try IGParser.snapshot(from: url, options: options) })
            }
            if !looseJSONs.isEmpty {
                results.append(Result { try IGParser.snapshot(fromJSONFiles: looseJSONs, options: options) })
            }

            var preview = IGImportPreview()
            for result in results {
                switch result {
                case .success(let snapshot): preview.snapshots.append(snapshot)
                case .failure(let error): preview.errors.append(error.localizedDescription)
                }
            }
            return preview
        }.value
    }

    /// Adiciona um snapshot vindo do download direto.
    @discardableResult
    func add(_ snapshot: IGSnapshot, skipDuplicates: Bool = true) -> Int {
        add([snapshot], skipDuplicates: skipDuplicates)
    }

    @discardableResult
    func add(_ snapshots: [IGSnapshot], skipDuplicates: Bool = true) -> Int {
        lastErrors = []
        lastMessage = nil
        return finishImport(snapshots.map { .success($0) }, skipDuplicates: skipDuplicates)
    }

    @discardableResult
    private func finishImport(_ results: [Result<IGSnapshot, Error>], skipDuplicates: Bool = true) -> Int {
        let original = snapshots
        var added = 0
        for r in results {
            switch r {
            case .success(let snap):
                let dup = snapshots.contains {
                    $0.hasSameLists(as: snap) && Calendar.current.isDate($0.date, inSameDayAs: snap.date)
                }
                if skipDuplicates && dup {
                    lastErrors.append(IGImportError.duplicate(snap.sourceName).localizedDescription)
                } else {
                    snapshots.append(snap)
                    added += 1
                }
            case .failure(let e):
                lastErrors.append(e.localizedDescription)
            }
        }
        if added > 0 {
            if save() {
                lastMessage = added == 1 ? "1 listagem importada." : "\(added) listagens importadas."
            } else {
                snapshots = original
                added = 0
            }
        }
        isImporting = false
        return added
    }

    // MARK: - Exportação CSV

    func historyCSV() -> String {
        var rows = ["data_export,evento,username,profile_url"]
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withFullDate]
        for c in changes where !c.isBaseline {
            let d = df.string(from: c.snapshot.date)
            let groups: [(IGEventKind, [String])] = [
                (.gainedFollower, c.gainedFollowers), (.lostFollower, c.lostFollowers),
                (.startedFollowing, c.startedFollowing), (.stoppedFollowing, c.stoppedFollowing),
            ]
            for (kind, users) in groups {
                for u in users { rows.append("\(d),\(kind.rawValue),\(u),https://www.instagram.com/\(u)") }
            }
            for r in c.renames {
                rows.append("\(d),\(csvField("Mudou de @\(r.from) para @\(r.to)")),\(r.to),https://www.instagram.com/\(r.to)")
            }
        }
        return rows.joined(separator: "\n") + "\n"
    }

    func listCSV(_ accounts: [IGAccount]) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let dir = IGProfileDirectory.shared
        var rows = ["username,nome,profile_url,desde,privada,verificada,comercial,seguidores,seguindo,posts,categoria,link,perfil_encontrado"]
        for a in accounts {
            let p = dir.profile(a.username)
            func yn(_ b: Bool?) -> String { b.map { $0 ? "sim" : "não" } ?? "" }
            func n(_ i: Int?) -> String { i.map(String.init) ?? "" }
            let found = p?.unavailable == true ? "não" : (p?.checkedAt != nil || p?.picURL != nil ? "sim" : "")
            rows.append([a.username, csvField(p?.displayName), a.profileURL.absoluteString, a.since.map(df.string) ?? "",
                         yn(p?.isPrivate), yn(p?.isVerified), yn(p?.isBusiness), n(p?.followerCount), n(p?.followingCount),
                         n(p?.postCount), csvField(p?.category), csvField(p?.externalURL), found].joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }
}

/// Campo de CSV com aspas quando necessário (nomes podem ter vírgula).
func csvField(_ s: String?) -> String {
    guard let s, !s.isEmpty else { return "" }
    guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return s }
    return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
}

// MARK: - Parser do export do Instagram

enum IGParser {
    private static let followersPattern = try! NSRegularExpression(pattern: #"(^|/)followers_\d+\.json$"#)
    private static let followingPattern = try! NSRegularExpression(pattern: #"(^|/)following\.json$"#)
    private static let datePattern = try! NSRegularExpression(pattern: #"(\d{4})-(\d{2})-(\d{2})"#)

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// Snapshot a partir de um .zip ou de uma pasta extraída.
    static func snapshot(from url: URL, options: IGImportOptions = .init()) throws -> IGSnapshot {
        let name = url.lastPathComponent
        var folder = url
        var tempDir: URL?
        defer { if let tempDir { try? FileManager.default.removeItem(at: tempDir) } }

        if url.pathExtension.lowercased() == "zip" {
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("ig-import-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            tempDir = tmp
            try unzip(url, to: tmp, name: name)
            folder = tmp
        }

        var files: [URL] = []
        if let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let f as URL in en where f.pathExtension.lowercased() == "json" { files.append(f) }
        }
        return try build(files: files, sourceName: name, dateHint: date(fromName: name) ?? modificationDate(url), options: options)
    }

    /// Snapshot a partir de JSONs soltos (followers_1.json, following.json…).
    static func snapshot(fromJSONFiles files: [URL], options: IGImportOptions = .init()) throws -> IGSnapshot {
        let name = files.map(\.lastPathComponent).sorted().joined(separator: ", ")
        let hint = files.compactMap(modificationDate).max()
        return try build(files: files, sourceName: name, dateHint: hint, options: options)
    }

    private static func build(files: [URL], sourceName: String, dateHint: Date?, options: IGImportOptions) throws -> IGSnapshot {
        var followers: [String: IGAccount] = [:]
        var following: [String: IGAccount] = [:]
        var foundFollowers = false
        var foundFollowing = false
        var foundAny = false

        for f in files.sorted(by: { $0.path < $1.path }) {
            let path = f.path
            let isFollowers = matches(followersPattern, path)
            let isFollowing = matches(followingPattern, path)
            guard isFollowers || isFollowing else { continue }
            foundAny = true
            guard (isFollowers && options.scope.includesFollowers) || (isFollowing && options.scope.includesFollowing) else { continue }
            let data = try Data(contentsOf: f)
            guard let root = try? JSONSerialization.jsonObject(with: data), let items = items(in: root) else {
                throw IGImportError.invalidData(f.lastPathComponent)
            }
            if isFollowers { foundFollowers = true } else { foundFollowing = true }
            var parsed: [IGAccount] = []
            for item in items {
                let accounts = accounts(in: [item])
                guard !accounts.isEmpty else { throw IGImportError.invalidData(f.lastPathComponent) }
                parsed.append(contentsOf: accounts)
            }
            for acc in parsed {
                if isFollowers { followers[acc.username] = followers[acc.username] ?? acc }
                else { following[acc.username] = following[acc.username] ?? acc }
            }
        }
        guard foundAny else { throw IGImportError.noData(sourceName) }
        guard foundFollowers || foundFollowing else { throw IGImportError.missingList(sourceName) }
        let scope: IGImportScope = foundFollowers && foundFollowing ? .both : (foundFollowers ? .followers : .following)

        return IGSnapshot(
            id: UUID(),
            date: dateHint ?? Date(),
            importedAt: Date(),
            sourceName: sourceName,
            followers: followers.values.sorted { $0.username < $1.username },
            following: following.values.sorted { $0.username < $1.username },
            importedScope: scope
        )
    }

    /// Lê os dois formatos conhecidos: lista direta ou dict com uma lista
    /// (ex.: {"relationships_following": [...]}).
    static func accounts(in data: Data) -> [IGAccount] {
        guard let root = try? JSONSerialization.jsonObject(with: data), let items = items(in: root) else { return [] }
        return accounts(in: items)
    }

    private static func items(in root: Any) -> [[String: Any]]? {
        if let list = root as? [[String: Any]] {
            return list
        } else if let dict = root as? [String: Any],
                  let list = dict.values.first(where: { $0 is [[String: Any]] }) as? [[String: Any]] {
            return list
        }
        return nil
    }

    private static func accounts(in items: [[String: Any]]) -> [IGAccount] {
        var result: [IGAccount] = []
        for item in items {
            let title = (item["title"] as? String) ?? ""
            for s in (item["string_list_data"] as? [[String: Any]]) ?? [] {
                let href = (s["href"] as? String) ?? ""
                var user = (s["value"] as? String) ?? ""
                if user.isEmpty { user = title }
                if user.isEmpty { user = href.split(separator: "/").last.map(String.init) ?? "" }
                guard !user.isEmpty else { continue }
                let ts = (s["timestamp"] as? NSNumber)?.doubleValue
                result.append(IGAccount(username: user, since: ts.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }))
            }
        }
        return result
    }

    private static func unzip(_ zip: URL, to dest: URL, name: String) throws {
        #if os(iOS)
        // Só os JSON interessam (o export pode ter GBs de fotos).
        do { try ZipReader.extract(zip, to: dest) { $0.lowercased().hasSuffix(".json") } }
        catch { throw IGImportError.unzipFailed(name) }
        #else
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, dest.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw IGImportError.unzipFailed(name) }
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw IGImportError.unzipFailed(name) }
        #endif
    }

    /// O nome do export costuma ter a data: instagram-usuario-2026-11-09-abc.zip
    static func date(fromName name: String) -> Date? {
        guard let m = datePattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { return nil }
        let parts = (1...3).compactMap { Range(m.range(at: $0), in: name).flatMap { Int(name[$0]) } }
        guard parts.count == 3 else { return nil }
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour) = (parts[0], parts[1], parts[2], 12)
        return Calendar.current.date(from: c)
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}
