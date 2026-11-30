import Foundation

enum IGImportSource: String, CaseIterable, Identifiable {
    case api, files
    var id: String { rawValue }
    var title: String { self == .api ? "Via API" : "Arquivos" }
    var icon: String { self == .api ? "bolt.horizontal.circle" : "doc.zipper" }
    var subtitle: String {
        self == .api ? "Indicado para imports abaixo de 30 min" : "Indicado para imports mais demorados"
    }
}

enum IGImportScope: String, Codable, CaseIterable, Identifiable {
    case both, followers, following
    var id: String { rawValue }
    var includesFollowers: Bool { self != .following }
    var includesFollowing: Bool { self != .followers }
    var title: String {
        switch self {
        case .both: return "As duas listas"
        case .followers: return "Só seguidores"
        case .following: return "Só seguindo"
        }
    }
    var summary: String {
        switch self {
        case .both: return "Seguidores e seguindo"
        case .followers: return "Seguidores"
        case .following: return "Seguindo"
        }
    }
    var icon: String {
        switch self {
        case .both: return "arrow.left.arrow.right"
        case .followers: return "person.2.fill"
        case .following: return "person.crop.circle.badge.checkmark"
        }
    }
    var detail: String {
        switch self {
        case .both: return "Histórico e relações entre contas."
        case .followers: return "Quem chegou e quem deixou de te seguir."
        case .following: return "Contas que você começou ou deixou de seguir."
        }
    }
}

enum IGImportPace: String, Codable, CaseIterable, Identifiable {
    case standard, relaxed
    var id: String { rawValue }
    var title: String { self == .standard ? "Padrão" : "Mais tranquilo" }
    var requestGap: ClosedRange<Double> { self == .standard ? 5...10 : 10...18 }
    var longPause: ClosedRange<Double> { self == .standard ? 15...25 : 30...45 }
    var detail: String {
        self == .standard ? "5–10 s entre requisições" : "10–18 s entre requisições"
    }
}

struct IGImportOptions {
    var scope: IGImportScope = .both
    var pace: IGImportPace = .standard
    var pageSize = 12
    var longPauseEvery = 10
    var maxRetries = 3
    var skipDuplicates = true
    var customDate: Date?
    var name = ""
    var effectivePageSize: Int { [12, 24, 48].contains(pageSize) ? pageSize : 12 }

    func applying(to snapshot: IGSnapshot) -> IGSnapshot {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return IGSnapshot(
            id: snapshot.id, date: customDate ?? snapshot.date,
            importedAt: snapshot.importedAt,
            sourceName: title.isEmpty ? snapshot.sourceName : title,
            followers: snapshot.followers, following: snapshot.following,
            importedScope: snapshot.importedScope
        )
    }
}

enum IGImportTiming {
    static let warmup: ClosedRange<Double> = 4...8
    static let listDelay: ClosedRange<Double> = 15...25
    /// Margem aproximada de rede; pausas adicionais pedidas pelo Instagram não entram na previsão.
    static let pageLoad: ClosedRange<Double> = 2...8
    static let response: ClosedRange<Double> = 1...3
}

struct IGImportEstimate {
    let requests: Int
    let duration: ClosedRange<TimeInterval>
    /// Recomenda API apenas quando até a ponta mais lenta da previsão fica abaixo de 30 minutos.
    var recommendsAPI: Bool { duration.upperBound < 30 * 60 }
    var label: String { Self.label(for: duration) }

    init?(options: IGImportOptions, followers: Int?, following: Int?) {
        var counts: [Int] = []
        if options.scope.includesFollowers {
            guard let followers, followers >= 0 else { return nil }
            counts.append(followers)
        }
        if options.scope.includesFollowing {
            guard let following, following >= 0 else { return nil }
            counts.append(following)
        }
        let size = options.effectivePageSize
        // Cada lista faz ao menos uma requisição, inclusive uma lista vazia.
        let pageRequests = counts.reduce(0) { $0 + max(1, $1 / size + ($1 % size == 0 ? 0 : 1)) }
        requests = pageRequests
        let gaps = max(0, pageRequests - 1)
        let longPauses = gaps / max(1, options.longPauseEvery)
        let shortPauses = gaps - longPauses
        let transitions = counts.count - 1
        func seconds(upper: Bool) -> Double {
            func bound(_ range: ClosedRange<Double>) -> Double { upper ? range.upperBound : range.lowerBound }
            return bound(IGImportTiming.pageLoad) + bound(IGImportTiming.warmup)
                + Double(pageRequests) * bound(IGImportTiming.response)
                + Double(shortPauses) * bound(options.pace.requestGap)
                + Double(longPauses) * bound(options.pace.longPause)
                + Double(transitions) * bound(IGImportTiming.listDelay)
        }
        duration = seconds(upper: false)...seconds(upper: true)
    }

    func remaining(after elapsed: TimeInterval) -> String {
        guard elapsed < duration.upperBound else { return "Levando mais tempo que o previsto" }
        return Self.label(for: max(0, duration.lowerBound - elapsed)...max(0, duration.upperBound - elapsed))
    }

    static func label(for range: ClosedRange<TimeInterval>) -> String {
        if range.upperBound < 60 { return "Menos de 1 min" }
        let low = max(1, Int(ceil(range.lowerBound / 60)))
        let high = max(1, Int(ceil(range.upperBound / 60)))
        // Evita exibir "30 min" ao mesmo tempo que a API é indicada como abaixo de 30.
        if high == 30, range.upperBound < 30 * 60 {
            let seconds = Int(ceil(range.upperBound))
            return "Até \(seconds / 60) min \(seconds % 60) s"
        }
        if low == high { return "Cerca de \(minutes(high))" }
        if high < 60 { return "\(low)–\(high) min" }
        return "\(minutes(low)) a \(minutes(high))"
    }

    private static func minutes(_ value: Int) -> String {
        guard value >= 60 else { return "\(value) min" }
        let remainder = value % 60
        return remainder == 0 ? "\(value / 60) h" : "\(value / 60) h \(remainder) min"
    }
}

struct IGImportPreview {
    var snapshots: [IGSnapshot] = []
    var errors: [String] = []
    var followers: Int { snapshots.filter(\.includesFollowers).reduce(0) { $0 + $1.followers.count } }
    var following: Int { snapshots.filter(\.includesFollowing).reduce(0) { $0 + $1.following.count } }
}
