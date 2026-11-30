import AppKit
import Foundation
import SwiftUI

/// O que o Instagram devolve sobre cada conta nas listas de seguidores/seguindo.
/// Tudo vem de graça na mesma resposta da listagem: nenhuma requisição extra.
struct IGProfile: Codable, Hashable {
    var username: String
    /// ID numérico permanente da conta (não muda quando a pessoa troca de @).
    var pk: String?
    var fullName: String?
    var isPrivate: Bool?
    var isVerified: Bool?
    var picURL: String?
    var picID: String?
    var hasAnonymousPic: Bool?
    /// @s antigos desta mesma conta (detectados pelo `pk`).
    var previousUsernames: [String]?
    /// Novo @, quando esta conta trocou de nome de usuário.
    var renamedTo: String?
    /// `picID` da foto que está salva em disco.
    var cachedPicID: String?
    // Vêm só da consulta do perfil (busca em segundo plano / ficha aberta).
    var biography: String?
    var followerCount: Int?
    var followingCount: Int?
    var postCount: Int?
    /// Perfil não encontrado na consulta (desativado, trocou de @ ou te bloqueou).
    var unavailable: Bool?
    var externalURL: String?
    var category: String?
    var isBusiness: Bool?
    /// O perfil existe (visível sem login), mas não para a sua conta: provavelmente te bloqueou.
    var blockedYou: Bool?
    /// Última verificação de "existe / te bloqueou / sumiu".
    var statusCheckedAt: Date?
    /// Última leitura de seguidores/seguindo/posts (pela prévia sem login).
    var countsAt: Date?
    /// Última consulta do perfil completo.
    var checkedAt: Date?
    var firstSeen: Date
    var lastSeen: Date

    var displayName: String? {
        guard let n = fullName?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty else { return nil }
        return n
    }

    /// Identificador da foto atual (o ID quando existe; senão o caminho da URL, sem a assinatura).
    var picKey: String? {
        if let picID, !picID.isEmpty { return picID }
        guard let picURL, let u = URL(string: picURL) else { return nil }
        return u.path
    }

    /// Junta dados novos com os já conhecidos (o que vier nil mantém o anterior).
    func merged(with n: IGProfile) -> IGProfile {
        var r = n
        r.pk = n.pk ?? pk
        r.fullName = n.fullName ?? fullName
        r.isPrivate = n.isPrivate ?? isPrivate
        r.isVerified = n.isVerified ?? isVerified
        if n.picURL == nil { r.picURL = picURL; r.picID = picID }
        r.hasAnonymousPic = n.hasAnonymousPic ?? hasAnonymousPic
        r.biography = n.biography ?? biography
        r.followerCount = n.followerCount ?? followerCount
        r.followingCount = n.followingCount ?? followingCount
        r.postCount = n.postCount ?? postCount
        r.checkedAt = n.checkedAt ?? checkedAt
        r.externalURL = n.externalURL ?? externalURL
        r.category = n.category ?? category
        r.isBusiness = n.isBusiness ?? isBusiness
        r.blockedYou = n.blockedYou ?? blockedYou
        r.statusCheckedAt = n.statusCheckedAt ?? statusCheckedAt
        r.countsAt = n.countsAt ?? countsAt
        r.unavailable = n.unavailable ?? (n.picURL != nil || n.fullName != nil ? nil : unavailable)
        r.previousUsernames = previousUsernames
        r.cachedPicID = cachedPicID
        r.firstSeen = min(firstSeen, n.firstSeen)
        r.lastSeen = max(lastSeen, n.lastSeen)
        return r
    }

    /// Lê `data.user` de `/api/v1/users/web_profile_info/?username=`.
    static func fromWebProfile(_ u: [String: Any], checked: Date) -> IGProfile? {
        guard let name = u["username"] as? String, !name.isEmpty else { return nil }
        func count(_ k: String) -> Int? { ((u[k] as? [String: Any])?["count"] as? NSNumber)?.intValue }
        let pk = (u["id"] as? String) ?? (u["id"] as? NSNumber)?.stringValue
        return IGProfile(
            username: name,
            pk: pk,
            fullName: u["full_name"] as? String,
            isPrivate: u["is_private"] as? Bool,
            isVerified: u["is_verified"] as? Bool,
            picURL: u["profile_pic_url"] as? String,
            biography: u["biography"] as? String,
            followerCount: count("edge_followed_by"),
            followingCount: count("edge_follow"),
            postCount: count("edge_owner_to_timeline_media"),
            unavailable: false,
            externalURL: (u["external_url"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            category: (u["category_name"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            isBusiness: (u["is_business_account"] as? Bool) == true || (u["is_professional_account"] as? Bool) == true,
            checkedAt: checked,
            firstSeen: checked,
            lastSeen: checked
        )
    }

    /// Lê um usuário da resposta de `/api/v1/friendships/.../followers|following/`.
    static func fromAPI(_ u: [String: Any], seen: Date) -> IGProfile? {
        guard let name = u["username"] as? String, !name.isEmpty else { return nil }
        func str(_ k: String) -> String? {
            if let s = u[k] as? String, !s.isEmpty { return s }
            if let n = u[k] as? NSNumber { return n.stringValue }
            return nil
        }
        return IGProfile(
            username: name,
            pk: str("pk_id") ?? str("pk") ?? str("id"),
            fullName: u["full_name"] as? String,
            isPrivate: u["is_private"] as? Bool,
            isVerified: u["is_verified"] as? Bool,
            picURL: u["profile_pic_url"] as? String,
            picID: str("profile_pic_id"),
            hasAnonymousPic: u["has_anonymous_profile_picture"] as? Bool,
            // Está nas suas listas: com certeza não te bloqueou.
            blockedYou: false,
            firstSeen: seen,
            lastSeen: seen
        )
    }
}

/// Diretório local de perfis (nome, verificado, privado, foto) + cache das fotos.
///
/// As fotos são baixadas logo após o import (enquanto os links valem) e, com
/// prioridade, quando aparecem na tela. Vêm do CDN de imagens do Instagram (o mesmo
/// que o navegador usa ao rolar a lista), SEM cookies e sem a sessão: não são
/// chamadas de API nem ficam ligadas à sua conta.
@MainActor
final class IGProfileDirectory: ObservableObject {
    static let shared = IGProfileDirectory()

    /// Sem @Published de propósito: cada foto/contagem mudaria isto várias vezes por
    /// segundo e redesenharia a tela inteira. Os avisos saem agrupados (`changed()`).
    private(set) var profiles: [String: IGProfile] = [:] { didSet { changed() } }
    private var changePending = false

    /// Avisa a tela no máximo ~1x/s, e nunca durante a rolagem (espera ela parar).
    private func changed() {
        guard !changePending else { return }
        changePending = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            while Date().timeIntervalSince(IGScroll.lastScrollAt) < 0.6 {
                try? await Task.sleep(for: .milliseconds(250))
            }
            self?.changePending = false
            self?.objectWillChange.send()
        }
    }

    private let fileURL: URL
    let avatarsFolder: URL
    private let memory = NSCache<NSString, NSImage>()

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ArteusTools/InstagramTracker", isDirectory: true)
        fileURL = base.appendingPathComponent("profiles.json")
        avatarsFolder = base.appendingPathComponent("avatars", isDirectory: true)
        try? FileManager.default.createDirectory(at: avatarsFolder, withIntermediateDirectories: true)
        memory.countLimit = 3000
        load()
        // Versões anteriores marcavam "não encontrado" de forma pouco confiável
        // (endpoint 404 para todos / heurística da página de erro). Reverifica tudo.
        if !UserDefaults.standard.bool(forKey: "igUnavailableResetV2") {
            for (u, p) in profiles where p.unavailable == true {
                profiles[u]?.unavailable = nil
                profiles[u]?.checkedAt = nil
            }
            UserDefaults.standard.set(true, forKey: "igUnavailableResetV2")
            save()
        }
        // Ao abrir: completa as fotos que ainda faltam (ex.: import feito numa versão anterior).
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.prefetchAvatars()
        }
    }

    func profile(_ username: String) -> IGProfile? { profiles[username] }

    /// Nome completo, para busca e exibição.
    func name(_ username: String) -> String? { profiles[username]?.displayName }

    func matches(_ username: String, query: String) -> Bool {
        if username.lowercased().contains(query) { return true }
        guard let p = profiles[username] else { return false }
        if let n = p.displayName, n.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .contains(query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)) { return true }
        return p.previousUsernames?.contains { $0.lowercased().contains(query) } ?? false
    }

    // MARK: - Atualização a partir de um download

    /// Mescla os perfis recém-baixados, detecta trocas de @ e começa a baixar as fotos novas.
    func ingest(_ incoming: [IGProfile]) {
        guard !incoming.isEmpty else { return }
        var byPK: [String: String] = [:]
        for (u, p) in profiles where p.renamedTo == nil { if let pk = p.pk { byPK[pk] = u } }

        for var p in incoming {
            if let old = profiles[p.username] { p = old.merged(with: p) }
            // Mesma conta (mesmo pk) com outro @: troca de nome de usuário.
            if let pk = p.pk, let oldName = byPK[pk], oldName != p.username, var old = profiles[oldName] {
                var prev = (old.previousUsernames ?? []) + [oldName]
                prev.removeAll { $0 == p.username }
                p.previousUsernames = Array(NSOrderedSet(array: prev)) as? [String]
                p.firstSeen = min(p.firstSeen, old.firstSeen)
                old.renamedTo = p.username
                profiles[oldName] = old
                // Reaproveita a foto antiga até a nova chegar.
                if p.cachedPicID == nil, old.cachedPicID != nil {
                    try? FileManager.default.copyItem(at: avatarURL(oldName), to: avatarURL(p.username))
                    p.cachedPicID = old.cachedPicID
                }
            }
            p.renamedTo = nil
            profiles[p.username] = p
            if let pk = p.pk { byPK[pk] = p.username }
        }
        failed.removeAll() // links novos: vale tentar de novo
        save()
        // Logo depois do import os links acabaram de chegar e ainda valem: baixa tudo já.
        prefetchAvatars()
    }

    // MARK: - Fotos (sob demanda)

    /// Resultado de uma consulta de perfil (busca em segundo plano / ficha).
    func upsert(_ incoming: IGProfile) {
        let p = profiles[incoming.username].map { $0.merged(with: incoming) } ?? incoming
        profiles[p.username] = p
        failed.remove(p.username)
        scheduleSave()
        if p.picURL != nil { prefetchAvatars() }
    }

    /// Nem você nem um visitante sem login veem o perfil: desativado, apagado ou trocou de @.
    func markUnavailable(_ username: String) {
        let now = Date()
        var p = profiles[username] ?? IGProfile(username: username, firstSeen: now, lastSeen: now)
        p.unavailable = true
        p.blockedYou = false
        p.checkedAt = now
        p.statusCheckedAt = now
        profiles[username] = p
        scheduleSave()
    }

    /// Visível sem login, mas não para a sua conta.
    func markBlocked(_ incoming: IGProfile) {
        var p = incoming
        p.blockedYou = true
        p.unavailable = false
        p.statusCheckedAt = Date()
        upsert(p)
    }

    /// Dados com mais de 30 dias: vale renovar quando não houver pendências.
    func isStale(_ username: String) -> Bool {
        // As contagens sem login (IGCountsWorker) já renovam tudo a cada 7 dias sem usar a sua
        // sessão; a renovação pela sessão fica desligada.
        false
    }

    var cachedAvatarCount: Int { profiles.values.filter { $0.cachedPicID != nil }.count }
    var avatarTotal: Int { profiles.values.filter { $0.picURL != nil && $0.hasAnonymousPic != true && $0.renamedTo == nil }.count }

    /// Precisa (re)verificar se existe / te bloqueou desde a data informada (ex.: saiu dos seguidores).
    func needsStatus(_ username: String, since due: Date) -> Bool {
        (profiles[username]?.statusCheckedAt ?? .distantPast) < due
    }

    func clearUnavailable(_ username: String) {
        profiles[username]?.unavailable = nil
        profiles[username]?.checkedAt = nil
        scheduleSave()
    }

    /// Falta foto/nome (ex.: conta que só veio de um export do Instagram).
    func needsLookup(_ username: String) -> Bool {
        guard let p = profiles[username] else { return false } // a contagem anônima chega primeiro
        // O anônimo já trouxe nome/foto: não precisa da sua sessão.
        if p.countsAt != nil && p.picURL != nil { return false }
        // O anônimo não achou: só a sua sessão diz se é bloqueio ou conta sumida.
        if p.countsAt != nil && p.picURL == nil { return p.statusCheckedAt == nil && p.unavailable != true }
        return false
    }

    /// Ficha aberta: vale buscar seguidores/bio se nunca buscou ou faz mais de 7 dias.
    func needsDetails(_ username: String) -> Bool {
        guard let p = profiles[username] else { return true }
        if p.unavailable == true { return false }
        guard let c = p.checkedAt else { return true }
        return Date().timeIntervalSince(c) > 7 * 86_400
    }

    func avatarURL(_ username: String) -> URL {
        avatarsFolder.appendingPathComponent("\(username).jpg")
    }

    /// Foto já em memória (rápido, pode ser chamado no desenho).
    func cachedImage(_ username: String) -> NSImage? { memory.object(forKey: username as NSString) }

    /// Lê a foto do disco fora da thread principal.
    func loadImage(_ username: String) async -> NSImage? {
        if let m = cachedImage(username) { return m }
        guard profiles[username]?.cachedPicID != nil else { return nil }
        let url = avatarURL(username)
        let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
        guard let data, let img = NSImage(data: data) else { return nil }
        memory.setObject(img, forKey: username as NSString)
        return img
    }

    /// Foto já disponível (memória → disco). nil = mostrar as iniciais por enquanto.
    func image(_ username: String) -> NSImage? {
        let key = username as NSString
        if let img = memory.object(forKey: key) { return img }
        guard profiles[username]?.cachedPicID != nil,
              let img = NSImage(contentsOf: avatarURL(username)) else { return nil }
        memory.setObject(img, forKey: key)
        return img
    }

    /// Tamanho atual do cache de fotos, em bytes.
    func avatarCacheSize() async -> (bytes: Int, count: Int) {
        let folder = avatarsFolder
        return await Task.detached(priority: .utility) {
            let files = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])) ?? []
            let jpgs = files.filter { $0.pathExtension == "jpg" }
            let bytes = jpgs.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
            return (bytes, jpgs.count)
        }.value
    }

    // MARK: - Pré-carregamento (logo após o import)

    /// Uma foto por pessoa: se ela trocar de foto, o arquivo é substituído. Por isso
    /// o cache não cresce sem limite e não precisa de validade.
    private var prefetchQueue: [String] = []
    private var prefetchTask: Task<Void, Never>?
    private var prefetchAgain = false
    private var prefetchFails = 0

    private var pendingAvatars: [String] {
        profiles.values
            .filter { p in
                p.renamedTo == nil && p.hasAnonymousPic != true && p.picURL != nil
                    && (p.cachedPicID == nil || p.cachedPicID != p.picKey) && !failed.contains(p.username)
            }
            .sorted { $0.lastSeen > $1.lastSeen } // quem está nas listas atuais primeiro
            .map(\.username)
    }

    /// Baixa todas as fotos que faltam, em segundo plano. Usa 2 das 3 vagas de
    /// download, então o que aparece na tela continua passando na frente.
    func prefetchAvatars() {
        guard prefetchTask == nil else { prefetchAgain = true; return }
        let progress = IGAvatarPrefetch.shared
        prefetchTask = Task { [weak self] in
            repeat {
                guard let self, !Task.isCancelled else { break }
                self.prefetchAgain = false
                self.prefetchQueue = self.pendingAvatars
                self.prefetchFails = 0
                guard !self.prefetchQueue.isEmpty else { break }
                progress.begin(total: self.prefetchQueue.count)
                await withTaskGroup(of: Void.self) { group in
                    for _ in 0..<2 { group.addTask { await self.prefetchWorker() } }
                }
            } while self?.prefetchAgain == true && !Task.isCancelled
            progress.end()
            self?.prefetchTask = nil
        }
    }

    private func prefetchWorker() async {
        let progress = IGAvatarPrefetch.shared
        // Muitas falhas seguidas = links expirados: para e espera o próximo import.
        while !Task.isCancelled, prefetchFails < 25, !prefetchQueue.isEmpty {
            let u = prefetchQueue.removeFirst()
            let ok = await fetchAvatar(u) != nil
            prefetchFails = ok ? 0 : prefetchFails + 1
            progress.step()
        }
    }

    func cancelPrefetch() {
        prefetchTask?.cancel()
        prefetchQueue = []
    }

    /// Apaga todas as fotos salvas (elas voltam sob demanda enquanto os links valerem).
    func clearAvatars() {
        let files = (try? FileManager.default.contentsOfDirectory(at: avatarsFolder, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "jpg" { try? FileManager.default.removeItem(at: f) }
        for u in profiles.keys { profiles[u]?.cachedPicID = nil }
        memory.removeAllObjects()
        failed.removeAll()
        save()
    }

    /// Chamado quando um avatar aparece na tela: baixa a foto se ainda não tem
    /// (ou se mudou). Devolve a imagem nova, ou nil se não há nada a atualizar.
    func fetchAvatar(_ username: String) async -> NSImage? {
        guard let p = profiles[username], p.renamedTo == nil, p.hasAnonymousPic != true,
              let s = p.picURL, let url = URL(string: s),
              p.cachedPicID == nil || p.cachedPicID != p.picKey,
              !failed.contains(username) else { return nil }
        let t = inFlight[username] ?? Task<NSImage?, Never> { [weak self] in
            guard let self else { return nil }
            await self.acquire()
            defer { self.release(); self.inFlight[username] = nil }
            // Saiu da tela enquanto esperava a vez: não baixa.
            if Task.isCancelled { return nil }
            try? await Task.sleep(for: .milliseconds(Int.random(in: 120...350)))
            guard let (data, resp) = try? await self.session.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let img = NSImage(data: data) else {
                // Link expirado (403) etc.: não insiste nesta sessão; volta no próximo download.
                self.failed.insert(username)
                return nil
            }
            try? data.write(to: self.avatarURL(username), options: .atomic)
            self.profiles[username]?.cachedPicID = p.picKey
            self.memory.setObject(img, forKey: username as NSString)
            self.scheduleSave()
            return img
        }
        inFlight[username] = t
        watchers[username, default: 0] += 1
        defer { watchers[username, default: 1] -= 1 }
        return await withTaskCancellationHandler {
            await t.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancelIfWaiting(username) }
        }
    }

    /// Cancela só se ninguém mais na tela estiver esperando esta foto.
    private func cancelIfWaiting(_ username: String) {
        if (watchers[username] ?? 0) <= 1 { inFlight[username]?.cancel() }
    }

    private var watchers: [String: Int] = [:]

    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private var failed: Set<String> = []
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// Poucas fotos por vez, como um navegador rolando a lista com calma.
    private let maxConcurrent = 3
    private var saveTask: Task<Void, Never>?

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["User-Agent": IGWeb.userAgent, "Accept": "image/avif,image/webp,image/*"]
        return URLSession(configuration: config)
    }()

    private func acquire() async {
        while active >= maxConcurrent {
            await withCheckedContinuation { waiters.append($0) }
        }
        active += 1
    }

    private func release() {
        active -= 1
        if !waiters.isEmpty { waiters.removeFirst().resume() }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    // MARK: - Persistência

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        profiles = (try? dec.decode([String: IGProfile].self, from: data)) ?? [:]
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        if let data = try? enc.encode(profiles) { try? data.write(to: fileURL, options: .atomic) }
    }
}

// MARK: - Peças de UI

/// "@usuario ✓ 🔒" + nome completo embaixo (quando conhecido).
struct IGNameLabel: View {
    let username: String
    var font: Font = .body.weight(.medium)
    var showName = true
    @ObservedObject private var dir = IGProfileDirectory.shared

    var body: some View {
        let p = dir.profile(username)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text("@\(username)").font(font).foregroundStyle(.primary).lineLimit(1)
                IGAccountMarks(profile: p)
            }
            if showName, let n = p?.displayName {
                Text(n).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct IGAccountMarks: View {
    let profile: IGProfile?
    var size: CGFloat = 11
    var tips = true

    var body: some View {
        if profile?.isVerified == true {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white, Color.blue)
                .modifier(IGHoverTip(enabled: tips, width: 200) { tipView("Conta verificada", "Selo azul: perfil autêntico ou Meta Verified.", "checkmark.seal.fill", .blue) })
        }
        if profile?.isPrivate == true {
            Image(systemName: "lock.fill")
                .font(.system(size: size - 1))
                .foregroundStyle(.secondary)
                .modifier(IGHoverTip(enabled: tips, width: 200) { tipView("Conta privada", "Só seguidores aprovados veem os posts.", "lock.fill", .secondary) })
        }
    }

    private func tipView(_ t: String, _ d: String, _ icon: String, _ c: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon).font(.system(size: 11.5)).foregroundStyle(c)
            VStack(alignment: .leading, spacing: 1) {
                Text(t).font(.system(size: 11.5, weight: .semibold))
                Text(d).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
    }
}

// MARK: - Ordenar e filtrar listas pelo perfil

enum IGSort: String, CaseIterable, Identifiable {
    case standard = "Padrão"
    case followers = "Mais seguidores"
    case recent = "Mais recentes"
    case username = "@ de A a Z"
    case name = "Nome de A a Z"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .standard: return "list.bullet"
        case .followers: return "chart.bar.fill"
        case .recent: return "clock"
        case .username: return "at"
        case .name: return "textformat"
        }
    }

    @MainActor
    func apply(_ a: [IGAccount], profiles dir: IGProfileDirectory) -> [IGAccount] {
        switch self {
        case .standard: return a
        case .username: return a.sorted { $0.username < $1.username }
        case .recent: return a.sorted { ($0.since ?? .distantPast) > ($1.since ?? .distantPast) }
        case .followers:
            return a.sorted { (dir.profile($0.username)?.followerCount ?? -1) > (dir.profile($1.username)?.followerCount ?? -1) }
        case .name:
            func key(_ x: IGAccount) -> String { (dir.name(x.username) ?? "\u{FFFF}" + x.username).lowercased() }
            return a.sorted { key($0).localizedStandardCompare(key($1)) == .orderedAscending }
        }
    }
}

enum IGKindFilter: String, CaseIterable, Identifiable {
    case all = "Todas"
    case verified = "Verificadas"
    case privateOnly = "Privadas"
    case publicOnly = "Públicas"
    case business = "Comerciais / criadores"
    case blocked = "Te bloquearam"
    case unavailable = "Desativadas / sumiram"
    case unknown = "Sem dados ainda"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .all: return "person.2"
        case .verified: return "checkmark.seal.fill"
        case .privateOnly: return "lock.fill"
        case .publicOnly: return "globe"
        case .business: return "briefcase.fill"
        case .blocked: return "hand.raised.fill"
        case .unavailable: return "person.fill.questionmark"
        case .unknown: return "questionmark.circle"
        }
    }

    func accepts(_ p: IGProfile?) -> Bool {
        switch self {
        case .all: return true
        case .verified: return p?.isVerified == true
        case .privateOnly: return p?.isPrivate == true
        case .publicOnly: return p?.isPrivate == false
        case .business: return p?.isBusiness == true || p?.category != nil
        case .blocked: return p?.blockedYou == true
        case .unavailable: return p?.unavailable == true
        case .unknown: return p == nil || (p?.picURL == nil && p?.unavailable != true)
        }
    }
}

enum IGNum {
    /// 1.234 → "1,2 mil"; 2.300.000 → "2,3 mi".
    static func compact(_ n: Int) -> String { n.formatted(.number.notation(.compactName).locale(Locale(identifier: "pt_BR"))) }
}

// MARK: - Card "Sua audiência"

/// Resume quem são seus seguidores usando os dados de perfil conhecidos.
struct IGAudienceCard: View {
    let insights: IGInsights
    let onSelect: (String) -> Void
    let onFilter: (IGKindFilter) -> Void
    @ObservedObject private var dir = IGProfileDirectory.shared

    private struct Stats {
        var total = 0, known = 0, priv = 0, verified = 0, business = 0
        var top: [(String, Int)] = []
        var lostTop: [(String, Int)] = []
        var lostUnavailable = 0
    }

    private var stats: Stats {
        var s = Stats()
        let followers = insights.currentFollowers
        s.total = followers.count
        var withCount: [(String, Int)] = []
        for u in followers {
            guard let p = dir.profile(u), p.picURL != nil || p.checkedAt != nil else { continue }
            s.known += 1
            if p.isPrivate == true { s.priv += 1 }
            if p.isVerified == true { s.verified += 1 }
            if p.isBusiness == true || p.category != nil { s.business += 1 }
            if let n = p.followerCount { withCount.append((u, n)) }
        }
        s.top = Array(withCount.sorted { $0.1 > $1.1 }.prefix(5))
        var lost: [(String, Int)] = []
        for u in Set(insights.events(.lostFollower).map(\.username)) {
            let p = dir.profile(u)
            if p?.unavailable == true { s.lostUnavailable += 1 }
            if let n = p?.followerCount { lost.append((u, n)) }
        }
        s.lostTop = Array(lost.sorted { $0.1 > $1.1 }.prefix(3))
        return s
    }

    var body: some View {
        let s = stats
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sua audiência").font(.title3.bold())
                    Text(s.total == 0 ? "Importe seus seguidores para ver"
                         : "\(s.known.formatted()) de \(s.total.formatted()) seguidores com perfil conhecido")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if s.total > 0 {
                    Gauge(value: Double(s.known), in: 0...Double(max(s.total, 1))) {
                        EmptyView()
                    } currentValueLabel: {
                        Text(IGFmt.pct(Double(s.known) / Double(max(s.total, 1)))).font(.caption2.bold())
                    }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(IGStyle.gradient)
                    .scaleEffect(0.8)
                    .help("Perfis completos. O resto vai sendo completado em segundo plano.")
                }
            }

            if s.known > 0 {
                HStack(spacing: 10) {
                    tile("\(IGFmt.pct(Double(s.priv) / Double(s.known)))", "privadas", "lock.fill", .secondary) { onFilter(.privateOnly) }
                    tile(s.verified.formatted(), "verificadas", "checkmark.seal.fill", .blue) { onFilter(.verified) }
                    tile(s.business.formatted(), "comerciais", "briefcase.fill", IGStyle.orange) { onFilter(.business) }
                }
            }

            if !s.top.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MAIOR ALCANCE ENTRE SEUS SEGUIDORES").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                    ForEach(s.top, id: \.0) { u, n in
                        IGMiniRow(username: u, detail: "\(IGNum.compact(n)) seguidores", detailColor: IGStyle.purple, onSelect: onSelect)
                    }
                }
            }

            if !s.lostTop.isEmpty || s.lostUnavailable > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("QUEM SAIU").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                    ForEach(s.lostTop, id: \.0) { u, n in
                        IGMiniRow(username: u, detail: "\(IGNum.compact(n)) seguidores", detailColor: IGStyle.lost, onSelect: onSelect)
                    }
                    if s.lostUnavailable > 0 {
                        Label("\(s.lostUnavailable) \(s.lostUnavailable == 1 ? "conta que saiu não existe mais" : "contas que saíram não existem mais") (desativadas, trocaram de @ ou te bloquearam)",
                              systemImage: "person.fill.questionmark")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if s.known == 0 && s.total > 0 {
                Label("Os perfis vão sendo completados aos poucos (foto, nome, seguidores). Acompanhe pela pílula no topo.",
                      systemImage: "sparkles")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .igCard(padding: 20)
    }

    private func tile(_ v: String, _ l: String, _ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: icon).font(.callout).foregroundStyle(color)
                Text(v).font(.title3.bold()).monospacedDigit()
                Text(l).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Ver só as \(l) entre seus seguidores")
    }
}

// MARK: - Progresso do pré-carregamento de fotos

/// Separado do diretório para não redesenhar todos os avatares a cada foto.
@MainActor
final class IGAvatarPrefetch: ObservableObject {
    static let shared = IGAvatarPrefetch()
    @Published private(set) var total = 0
    @Published private(set) var done = 0
    var active: Bool { total > 0 }

    func begin(total: Int) { self.total = total; done = 0 }
    func step() { done = min(done + 1, total) }
    func end() { total = 0; done = 0 }
}

/// Atividades em segundo plano (fotos + busca de perfis), discretas no topo.
struct IGBackgroundActivity: View {
    @ObservedObject private var fetcher = IGProfileFetcher.shared
    @ObservedObject private var photos = IGAvatarPrefetch.shared

    var body: some View {
        if photos.active || fetcher.statusText != nil {
            HStack(spacing: 8) {
                Spacer()
                IGActionQueuePill()
                if photos.active { photosPill }
                IGProfileFetchPill()
            }
        }
    }

    private var photosPill: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(photos.done), total: Double(max(photos.total, 1)))
                .progressViewStyle(.circular).controlSize(.mini)
            Text("Atualizando fotos · \(photos.done.formatted()) de \(photos.total.formatted())")
                .monospacedDigit().lineLimit(1)
            Button { IGProfileDirectory.shared.cancelPrefetch() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Parar de baixar as fotos agora (as que aparecerem na tela ainda são baixadas)")
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        .help("Fotos de perfil vindas do CDN de imagens, sem usar sua sessão. Uma por pessoa; troca de foto substitui o arquivo.")
    }
}

/// Momento da última rolagem (para não redesenhar listas no meio dela).
@MainActor
enum IGScroll {
    static var lastScrollAt = Date.distantPast
    private static var monitor: Any?
    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            lastScrollAt = Date()
            return e
        }
    }
}
