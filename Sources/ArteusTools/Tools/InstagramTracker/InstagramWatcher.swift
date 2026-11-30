import Foundation
import SwiftUI

/// Vigia em segundo plano: mantém tudo em dia entre um sync e outro.
/// 1. Pendências (fotos, perfis sem dados, quem saiu) — feitas pelo buscador e pelo pré-carregamento.
/// 2. A cada ~45 min, uma verificação rápida dos números do SEU perfil, lida como uma
///    prévia de link (sem login, sem a sua sessão: zero risco para a conta). Se os números
///    mudaram desde o último sync, avisa — aí vale sincronizar.
@MainActor
final class IGWatcher: ObservableObject {
    static let shared = IGWatcher()

    struct Check: Equatable, Codable {
        let at: Date
        let followers: Int?
        let following: Int?
        /// Sync ao qual esta leitura serve de referência.
        var syncDate: Date?
    }

    @Published private(set) var lastCheck: Check?
    /// Primeira leitura depois do último sync. As próximas leituras comparam com ela
    /// (o número público do perfil conta desativadas etc., então não bate com a lista).
    @Published private(set) var baseline: Check? {
        didSet {
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            UserDefaults.standard.set(baseline.flatMap { try? enc.encode($0) }, forKey: "igWatcherBaseline")
        }
    }
    @Published private(set) var nextCheckAt: Date?
    @Published private(set) var checking = false
    @Published private(set) var problem: String?
    @Published var ownUsername: String {
        didSet {
            UserDefaults.standard.set(ownUsername, forKey: "igOwnUsername")
            if oldValue != ownUsername { baseline = nil } // outra conta: outra referência
            Task { await checkNow() }
        }
    }

    /// Números do último sync (vêm da tela do Instagram).
    private(set) var syncFollowers: Int?
    private(set) var syncFollowing: Int?
    private(set) var syncDate: Date?
    private var timer: Task<Void, Never>?
    private var background: [String] = []
    private var statusDue: [String: Date] = [:]

    private init() {
        ownUsername = UserDefaults.standard.string(forKey: "igOwnUsername") ?? ""
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let d = UserDefaults.standard.data(forKey: "igWatcherBaseline") { baseline = try? dec.decode(Check.self, from: d) }
    }

    /// Diferença desde o último sync (nil = sem dado ou sem mudança).
    var followersDelta: Int? {
        guard let a = lastCheck?.followers, let b = baseline?.followers, a != b else { return nil }
        return a - b
    }
    var followingDelta: Int? {
        guard let a = lastCheck?.following, let b = baseline?.following, a != b else { return nil }
        return a - b
    }
    var changedSinceSync: Bool { followersDelta != nil || followingDelta != nil }

    /// Chamado pela tela sempre que as listagens mudam.
    func update(followers: Int?, following: Int?, date: Date?, background: [String], statusDue: [String: Date]) {
        syncFollowers = followers
        syncFollowing = following
        syncDate = date
        self.background = background
        self.statusDue = statusDue
        // Sync novo: a referência antiga não vale mais. A próxima leitura vira a referência
        // (feita já, para ficar o mais perto possível do momento do sync).
        if let date, baseline?.syncDate != date {
            baseline = nil
            if let c = lastCheck, c.at < date { lastCheck = nil }
            Task { await checkNow() }
        }
        IGProfileFetcher.shared.setBackground(background, statusDue: statusDue)
        IGCountsWorker.shared.setTargets(background)
        startTimer()
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                let wait = Double.random(in: 40...50) * 60
                self.nextCheckAt = Date().addingTimeInterval(wait)
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Uma rodada: retoma pendências/renovações e confere os números do perfil.
    private func tick() async {
        IGProfileDirectory.shared.prefetchAvatars()
        IGProfileFetcher.shared.setBackground(background, statusDue: statusDue)
        IGCountsWorker.shared.setTargets(background)
        await checkNow()
    }

    func checkNow() async {
        if ownUsername.isEmpty { await detectUsername() }
        let user = ownUsername.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "")
        guard !user.isEmpty else { problem = "Informe o seu @ para a verificação rápida."; return }
        checking = true
        defer { checking = false }
        switch await IGAnonymousProfile.fetch(user) {
        case .exists(let p):
            problem = nil
            let c = Check(at: Date(), followers: p.followerCount, following: p.followingCount, syncDate: syncDate)
            if baseline == nil || baseline?.syncDate != syncDate { baseline = c }
            lastCheck = c
        case .missing:
            problem = "Não achei o perfil @\(user). Confira o seu @."
        case .unknown(let why):
            problem = "Verificação rápida falhou (\(why)). Tento de novo mais tarde."
        }
    }

    /// Descobre o seu @ pela sessão (uma vez).
    private func detectUsername() async {
        guard let uid = await IGWeb.loggedUserID() else { return }
        // O seu perfil aparece com o seu ID nas listas de quem você segue de volta? Não: tenta o diretório.
        if let p = IGProfileDirectory.shared.profiles.values.first(where: { $0.pk == uid }) {
            ownUsername = p.username
            return
        }
        let fetcher = IGProfileFetcher.shared
        guard (try? await fetcher.preparePage()) != nil else { return }
        // Dois endereços que o próprio site usa; o primeiro que responder com o @ vale.
        let attempts: [(String, (([String: Any]) -> String?))] = [
            ("https://www.instagram.com/api/v1/accounts/edit/web_form_data/", { ($0["form_data"] as? [String: Any])?["username"] as? String }),
            ("https://www.instagram.com/api/v1/users/\(uid)/info/", { ($0["user"] as? [String: Any])?["username"] as? String }),
        ]
        for (url, pick) in attempts {
            try? await Task.sleep(for: .seconds(Double.random(in: 2...4)))
            guard let r = try? await fetcher.webView.callAsyncJavaScript(
                    IGDirectDownloader.fetchJS, arguments: ["url": url, "appID": IGWeb.appID], contentWorld: .page) as? [String: Any],
                  let body = r["body"] as? String,
                  let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any],
                  let name = pick(json), !name.isEmpty else { continue }
            IGDirectDownloader.log("Seu @ detectado: \(name)")
            ownUsername = name
            return
        }
    }
}

// MARK: - Aviso no painel

struct IGChangeBanner: View {
    @ObservedObject private var w = IGWatcher.shared
    let onSync: () -> Void

    var body: some View {
        if w.changedSinceSync, let c = w.lastCheck {
            HStack(spacing: 14) {
                Image(systemName: "bell.badge.fill")
                    .font(.title3).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(IGStyle.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Algo mudou desde o último sync").font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                    Text("Verificado \(IGFmt.relative(c.at))").font(.caption).foregroundStyle(.tertiary)
                }
                Spacer()
                Button(action: onSync) { Label("Sincronizar", systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(.borderedProminent).tint(IGStyle.magenta).controlSize(.large)
            }
            .igCard(padding: 16)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var detail: String {
        var parts: [String] = []
        if let d = w.followersDelta { parts.append("\(d > 0 ? "+" : "")\(d) seguidores") }
        if let d = w.followingDelta { parts.append("\(d > 0 ? "+" : "")\(d) seguindo") }
        let since = w.baseline.map { " desde \(IGFmt.relative($0.at))" } ?? ""
        return parts.joined(separator: " · ") + " no perfil\(since). Sincronize para ver quem."
    }
}

// MARK: - Seção na central de segundo plano

struct IGWatcherSection: View {
    @ObservedObject private var w = IGWatcher.shared
    @ObservedObject private var f = IGProfileFetcher.shared
    @ObservedObject private var dir = IGProfileDirectory.shared
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SEGUNDO PLANO").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
            row("photo.stack", "Fotos", "\(dir.cachedAvatarCount.formatted()) de \(dir.avatarTotal.formatted()) salvas")
            row("tray.full", "Pendências desde o sync", f.pendingCount == 0 ? "nenhuma" : "\(f.pendingCount.formatted())")
            IGCountsRow()
            HStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right").frame(width: 16).foregroundStyle(.secondary)
                Text("Verificação rápida").font(.callout)
                Spacer()
                if w.checking { ProgressView().controlSize(.mini) }
                Text(checkText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Button { Task { await w.checkNow() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(w.checking)
                    .igTip("Conferir agora os números do seu perfil (sem usar sua sessão)")
            }
            if let b = w.baseline, let f = b.followers {
                Text("Referência: \(f.formatted()) seguidores\(b.following.map { " · \($0.formatted()) seguindo" } ?? "") no perfil, lida \(IGFmt.relative(b.at)), logo após o sync. Comparo sempre com esse número, não com a lista.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let p = w.problem {
                Text(p).font(.caption).foregroundStyle(.orange)
            }
            HStack(spacing: 6) {
                Text("Seu @").font(.caption).foregroundStyle(.secondary)
                if editing {
                    TextField("usuario", text: $draft).textFieldStyle(.roundedBorder).font(.caption)
                        .onSubmit { w.ownUsername = draft; editing = false }
                    Button("OK") { w.ownUsername = draft; editing = false }.font(.caption)
                } else {
                    Text(w.ownUsername.isEmpty ? "não definido" : "@\(w.ownUsername)").font(.caption.weight(.medium))
                    Button("Alterar") { draft = w.ownUsername; editing = true }.buttonStyle(.link).font(.caption)
                }
            }
        }
    }

    private var checkText: String {
        guard let c = w.lastCheck else { return w.nextCheckAt.map { "próxima \(IGFmt.relative($0))" } ?? "aguardando" }
        if w.baseline?.at == c.at { return "referência salva · \(IGFmt.relative(c.at))" }
        if w.changedSinceSync { return "mudou · \(IGFmt.relative(c.at))" }
        return "nada mudou · \(IGFmt.relative(c.at))"
    }

    private func row(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).frame(width: 16).foregroundStyle(.secondary)
            Text(label).font(.callout)
            Spacer()
            Text(value).font(.caption.weight(.medium)).monospacedDigit()
        }
    }
}
