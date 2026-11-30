import Foundation

/// Uma conta numa lista (seguidores ou seguindo), com a data em que a relação começou
/// segundo o export do Instagram (quando disponível).
struct IGAccount: Codable, Hashable {
    let username: String
    let since: Date?
    /// ID permanente da conta (só nas listagens baixadas pela API). Permite
    /// reconhecer quem trocou de @ em vez de contar como saída + entrada.
    var pk: String? = nil

    var profileURL: URL { URL(string: "https://www.instagram.com/\(username)")! }
}

/// Uma "foto" das suas listas num momento: um export importado.
struct IGSnapshot: Codable, Identifiable, Hashable {
    let id: UUID
    /// Data do export (extraída do nome do arquivo quando possível).
    var date: Date
    let importedAt: Date
    let sourceName: String
    let followers: [IGAccount]
    let following: [IGAccount]
    /// nil mantém compatibilidade com as listagens antigas, que continham ambas.
    var importedScope: IGImportScope? = nil
    /// Preenchidos nos insights quando uma lista vem de uma coleta anterior.
    var followersCollectedAt: Date? = nil
    var followingCollectedAt: Date? = nil

    var scope: IGImportScope { importedScope ?? .both }
    var includesFollowers: Bool { scope.includesFollowers }
    var includesFollowing: Bool { scope.includesFollowing }
    var followersDate: Date? { includesFollowers ? date : followersCollectedAt }
    var followingDate: Date? { includesFollowing ? date : followingCollectedAt }
    var hasBothLists: Bool { followersDate != nil && followingDate != nil }

    var followerSet: Set<String> { Set(followers.map(\.username)) }
    var followingSet: Set<String> { Set(following.map(\.username)) }

    /// Você segue, mas não te seguem de volta.
    var notFollowingBack: [IGAccount] {
        guard hasBothLists else { return [] }
        let f = followerSet
        return following.filter { !f.contains($0.username) }
    }

    /// Te seguem, mas você não segue de volta.
    var fans: [IGAccount] {
        guard hasBothLists else { return [] }
        let f = followingSet
        return followers.filter { !f.contains($0.username) }
    }

    /// Mesmo conteúdo (para evitar importar o mesmo export duas vezes).
    func hasSameLists(as other: IGSnapshot) -> Bool {
        scope == other.scope && followerSet == other.followerSet && followingSet == other.followingSet
    }
}

/// A mesma conta (mesmo `pk`) aparecendo com outro @.
struct IGRename: Hashable {
    let from: String
    let to: String
}

/// O que mudou entre dois snapshots consecutivos.
struct IGChange: Identifiable {
    var id: UUID { snapshot.id }
    let snapshot: IGSnapshot
    let previous: IGSnapshot?
    let gainedFollowers: [String]
    let lostFollowers: [String]
    let startedFollowing: [String]
    let stoppedFollowing: [String]
    /// Trocas de @ (já removidas das listas de entrada/saída acima).
    let renames: [IGRename]

    var isBaseline: Bool {
        guard let previous else { return true }
        return !(snapshot.includesFollowers && previous.followersDate != nil)
            && !(snapshot.includesFollowing && previous.followingDate != nil)
    }
    var hasChanges: Bool {
        !(gainedFollowers.isEmpty && lostFollowers.isEmpty && startedFollowing.isEmpty && stoppedFollowing.isEmpty && renames.isEmpty)
    }

    init(snapshot: IGSnapshot, previous: IGSnapshot?) {
        self.snapshot = snapshot
        self.previous = previous
        guard let previous else {
            gainedFollowers = []; lostFollowers = []; startedFollowing = []; stoppedFollowing = []; renames = []
            return
        }
        let (nf, pf) = (snapshot.followerSet, previous.followerSet)
        let (ng, pg) = (snapshot.followingSet, previous.followingSet)
        let compareFollowers = snapshot.includesFollowers && previous.followersDate != nil
        let compareFollowing = snapshot.includesFollowing && previous.followingDate != nil
        var gained = compareFollowers ? nf.subtracting(pf) : []
        var lost = compareFollowers ? pf.subtracting(nf) : []
        var started = compareFollowing ? ng.subtracting(pg) : []
        var stopped = compareFollowing ? pg.subtracting(ng) : []

        // Quem "saiu" com um @ e "entrou" com outro, mas tem o mesmo pk, só trocou de nome.
        var pkOld: [String: String] = [:], pkNew: [String: String] = [:]
        for a in previous.followers + previous.following { if let pk = a.pk { pkOld[a.username] = pk } }
        for a in snapshot.followers + snapshot.following { if let pk = a.pk { pkNew[a.username] = pk } }
        var newByPK: [String: String] = [:]
        for u in gained.union(started) { if let pk = pkNew[u] { newByPK[pk] = u } }
        var found: [IGRename] = []
        for u in lost.union(stopped) {
            guard let pk = pkOld[u], let to = newByPK[pk] else { continue }
            found.append(IGRename(from: u, to: to))
            // Só some das listas quando a relação continua igual (saiu+entrou na mesma lista).
            if lost.contains(u) && gained.contains(to) { lost.remove(u); gained.remove(to) }
            if stopped.contains(u) && started.contains(to) { stopped.remove(u); started.remove(to) }
        }
        renames = found.sorted { $0.to < $1.to }
        gainedFollowers = gained.sorted()
        lostFollowers = lost.sorted()
        startedFollowing = started.sorted()
        stoppedFollowing = stopped.sorted()
    }
}

/// Tipo de evento no histórico (usado na exportação CSV).
enum IGEventKind: String, CaseIterable {
    case gainedFollower = "Começou a te seguir"
    case lostFollower = "Deixou de te seguir"
    case startedFollowing = "Você começou a seguir"
    case stoppedFollowing = "Você deixou de seguir"
    case renamed = "Mudou de @"
}

// MARK: - Insights (pré-calculados sempre que os snapshots mudam)

/// Um evento detectado entre duas listagens consecutivas.
struct IGEvent: Identifiable, Hashable {
    let username: String
    let kind: IGEventKind
    /// Listagem em que a mudança apareceu.
    let date: Date
    /// Listagem anterior (a mudança aconteceu entre `fromDate` e `date`).
    let fromDate: Date
    /// Para `.renamed`: o @ anterior.
    var oldUsername: String? = nil
    var id: String { "\(kind.rawValue)|\(username)|\(date.timeIntervalSince1970)" }
}

/// Desde quando uma relação existe. `exact` = data veio do export do Instagram;
/// senão é a primeira listagem em que a conta apareceu.
struct IGSince: Hashable {
    let date: Date
    let exact: Bool
}

struct IGPersonDetail {
    let username: String
    let followsYou: Bool
    let youFollow: Bool
    let followerSince: IGSince?
    let followingSince: IGSince?
    /// Em ordem cronológica.
    let events: [IGEvent]
    var followersKnown = true
    var followingKnown = true
    /// @s anteriores desta conta, detectados nas suas listagens.
    var previousUsernames: [String] = []
    var profileURL: URL { URL(string: "https://www.instagram.com/\(username)")! }
}

struct IGSeriesPoint: Identifiable {
    let date: Date
    let followers: Int
    let following: Int
    let mutual: Int
    var hasFollowers = true
    var hasFollowing = true
    var hasBothLists: Bool { hasFollowers && hasFollowing }
    var notBack: Int { hasBothLists ? following - mutual : 0 }
    var fans: Int { hasBothLists ? followers - mutual : 0 }
    var id: Date { date }
}

struct IGInsights {
    let ordered: [IGSnapshot]
    /// Mais recente primeiro.
    let changes: [IGChange]
    /// Mais recente primeiro.
    let events: [IGEvent]
    let series: [IGSeriesPoint]
    let currentFollowers: Set<String>
    let currentFollowing: Set<String>
    let notFollowingBack: [IGAccount]
    let fans: [IGAccount]
    private let followerSince: [String: IGSince]
    private let followingSince: [String: IGSince]
    private let eventsByUser: [String: [IGEvent]]
    /// novo @ → @s antigos.
    private let aliases: [String: [String]]

    var latest: IGSnapshot? { ordered.last }
    var previous: IGSnapshot? { ordered.count > 1 ? ordered[ordered.count - 2] : nil }
    /// Mudança da última listagem em relação à anterior (nil se só há uma).
    var latestChange: IGChange? { changes.first.flatMap { $0.isBaseline ? nil : $0 } }
    var mutualCount: Int { series.last?.mutual ?? 0 }

    init(snapshots: [IGSnapshot]) {
        // Resolve cada lista separadamente em ordem cronológica. Uma importação
        // parcial nunca transforma a lista não coletada numa lista vazia.
        var o: [IGSnapshot] = []
        for s in snapshots.sorted(by: { $0.date == $1.date ? $0.importedAt < $1.importedAt : $0.date < $1.date }) {
            let previous = o.last
            o.append(IGSnapshot(
                id: s.id, date: s.date, importedAt: s.importedAt, sourceName: s.sourceName,
                followers: s.includesFollowers ? s.followers : (previous?.followers ?? []),
                following: s.includesFollowing ? s.following : (previous?.following ?? []),
                importedScope: s.importedScope,
                followersCollectedAt: s.includesFollowers ? s.date : previous?.followersDate,
                followingCollectedAt: s.includesFollowing ? s.date : previous?.followingDate
            ))
        }
        ordered = o

        var ch: [IGChange] = []
        var ev: [IGEvent] = []
        for i in o.indices {
            let c = IGChange(snapshot: o[i], previous: i > 0 ? o[i - 1] : nil)
            ch.append(c)
            guard let p = c.previous else { continue }
            let groups: [(IGEventKind, [String])] = [
                (.lostFollower, c.lostFollowers), (.gainedFollower, c.gainedFollowers),
                (.stoppedFollowing, c.stoppedFollowing), (.startedFollowing, c.startedFollowing),
            ]
            for (kind, users) in groups {
                let from = (kind == .lostFollower || kind == .gainedFollower) ? p.followersDate : p.followingDate
                for u in users { ev.append(IGEvent(username: u, kind: kind, date: c.snapshot.date, fromDate: from ?? p.date)) }
            }
            for r in c.renames {
                ev.append(IGEvent(username: r.to, kind: .renamed, date: c.snapshot.date, fromDate: p.date, oldUsername: r.from))
            }
        }
        changes = ch.reversed()
        events = ev.reversed()
        // Histórico segue a pessoa através das trocas de @.
        var aliases: [String: [String]] = [:]
        for e in ev where e.kind == .renamed {
            if let old = e.oldUsername { aliases[e.username, default: []] += [old] + (aliases[old] ?? []) }
        }
        self.aliases = aliases
        var byUser = Dictionary(grouping: ev, by: \.username)
        for (new, olds) in aliases {
            var seen = Set((byUser[new] ?? []).map(\.id))
            for old in olds { byUser[new, default: []] += (byUser[old] ?? []).filter { seen.insert($0.id).inserted } }
        }
        eventsByUser = byUser

        series = o.map { s in
            let f = s.followerSet, g = s.followingSet
            return IGSeriesPoint(date: s.date, followers: f.count, following: g.count, mutual: f.intersection(g).count,
                                 hasFollowers: s.followersDate != nil, hasFollowing: s.followingDate != nil)
        }

        let last = o.last
        currentFollowers = last?.followerSet ?? []
        currentFollowing = last?.followingSet ?? []
        notFollowingBack = last?.notFollowingBack ?? []
        fans = last?.fans ?? []

        var fs: [String: IGSince] = [:], gs: [String: IGSince] = [:]
        for s in o {
            if s.includesFollowers { for a in s.followers { Self.merge(&fs, a, seen: s.date) } }
            if s.includesFollowing { for a in s.following { Self.merge(&gs, a, seen: s.date) } }
        }
        // Depois de trocar de @, "desde quando" continua valendo o do @ antigo.
        for (new, olds) in aliases {
            for old in olds {
                if let o = fs[old], fs[new].map({ o.date < $0.date }) ?? false { fs[new] = o }
                if let o = gs[old], gs[new].map({ o.date < $0.date }) ?? false { gs[new] = o }
            }
        }
        followerSince = fs
        followingSince = gs
    }

    private static func merge(_ d: inout [String: IGSince], _ a: IGAccount, seen: Date) {
        let cand = IGSince(date: a.since ?? seen, exact: a.since != nil)
        guard let cur = d[a.username] else { d[a.username] = cand; return }
        if cand.exact && (!cur.exact || cand.date < cur.date) { d[a.username] = cand }
    }

    func events(_ kind: IGEventKind) -> [IGEvent] { events.filter { $0.kind == kind } }

    func person(_ username: String) -> IGPersonDetail {
        IGPersonDetail(
            username: username,
            followsYou: currentFollowers.contains(username),
            youFollow: currentFollowing.contains(username),
            followerSince: followerSince[username],
            followingSince: followingSince[username],
            events: (eventsByUser[username] ?? []).sorted { $0.date < $1.date },
            followersKnown: latest?.followersDate != nil,
            followingKnown: latest?.followingDate != nil,
            previousUsernames: aliases[username] ?? []
        )
    }
}
