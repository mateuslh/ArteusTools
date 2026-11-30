import Foundation
import SwiftUI
import WebKit

/// Seguir / deixar de seguir direto do app — uma conta por vez ou em lote, aos poucos.
///
/// Abre o perfil numa WebView invisível com a sua sessão e clica nos botões do
/// próprio site ("Seguindo" → "Deixar de seguir"), conferindo o resultado. Assim não
/// depende de endereços internos que o Instagram muda.
///
/// Fila persistente (`action-queue.json`): sobrevive a fechar o app e continua de onde parou.
/// Proteções:
/// - 25–45 s entre ações e uma pausa de 2–4 min a cada 10;
/// - limite diário (ajustável; padrão 60) — no dia seguinte continua sozinha;
/// - se o Instagram barrar ("tente novamente mais tarde") ou várias ações seguidas
///   falharem, a fila para e só volta numa próxima janela: 3 h → 8 h → 24 h.
@MainActor
final class IGActionQueue: ObservableObject {
    static let shared = IGActionQueue()

    enum Kind: String, Codable { case follow, unfollow }

    struct Done: Codable, Hashable {
        let kind: Kind
        let at: Date
    }

    struct Item: Codable, Hashable, Identifiable {
        let username: String
        let kind: Kind
        let addedAt: Date
        var attempts = 0
        var lastError: String?
        var id: String { username }
    }

    enum Status: Equatable {
        case queued(position: Int)
        case running
        case done(Kind, Date)
        case failed(String)
    }

    enum State: Equatable {
        case idle
        case running
        case waiting(Date)        // espaçamento entre ações
        case paused               // pelo usuário
        case cooling(Date)        // o Instagram barrou: próxima janela
        case dailyLimit(Date)     // volta à meia-noite
        case needsLogin
    }

    /// Tudo que precisa sobreviver a fechar o app.
    private struct Persisted: Codable {
        var items: [Item] = []
        var failed: [String: String] = [:]
        var paused = false
        var blockedUntil: Date?
        var strikes = 0
        var lastBlockAt: Date?
        var lastBlockReason: String?
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var running: String?
    @Published private(set) var done: [String: Done] = [:]
    @Published private(set) var failed: [String: String] = [:]
    @Published private(set) var doneToday = 0
    @Published private(set) var state: State = .idle
    @Published private(set) var lastBlockReason: String?
    @Published private(set) var sessionDone = 0
    private var blockedUntil: Date?
    private var strikes = 0
    private var lastBlockAt: Date?
    private var paused = false

    /// Compatibilidade com quem só olha a fila.
    var queue: [Item] { items }
    var halted: String? {
        switch state {
        case .cooling(let d): return "O Instagram barrou as ações. Volto sozinho \(IGFmt.relative(d))."
        case .needsLogin: return "Sessão expirada. Entre no Instagram de novo."
        default: return nil
        }
    }

    var dailyLimit: Int {
        get { let v = UserDefaults.standard.integer(forKey: "igActionLimit"); return v > 0 ? v : 60 }
        set { UserDefaults.standard.set(min(150, max(10, newValue)), forKey: "igActionLimit"); objectWillChange.send(); kick() }
    }

    private let gap: ClosedRange<Double> = 25...45
    private let longPause: ClosedRange<Double> = 120...240
    private let longPauseEvery = 10
    private var consecutiveFailures = 0
    private var lastActionAt: Date?
    private var loop: Task<Void, Never>?
    private var loopID = 0
    private let doneURL: URL
    private let stateURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ArteusTools/InstagramTracker")
        doneURL = base.appendingPathComponent("actions.json")
        stateURL = base.appendingPathComponent("action-queue.json")
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: doneURL), let d = try? dec.decode([String: Done].self, from: data) { done = d }
        if let data = try? Data(contentsOf: stateURL), let p = try? dec.decode(Persisted.self, from: data) {
            items = p.items; failed = p.failed; paused = p.paused
            blockedUntil = p.blockedUntil; strikes = p.strikes
            lastBlockAt = p.lastBlockAt; lastBlockReason = p.lastBlockReason
        }
        rollDay()
        // Retoma a fila que ficou de uma sessão anterior.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            self?.kick()
        }
    }

    // MARK: - Consulta

    func status(_ username: String) -> Status? {
        if running == username { return .running }
        if let i = items.firstIndex(where: { $0.username == username }) { return .queued(position: i + 1) }
        if let f = failed[username] { return .failed(f) }
        if let d = done[username] { return .done(d.kind, d.at) }
        return nil
    }

    /// Ação feita pelo app depois de uma data (ex.: depois da última listagem).
    func doneAfter(_ username: String, _ date: Date?) -> Done? {
        guard let d = done[username] else { return nil }
        if let date, d.at < date { return nil }
        return d
    }

    /// Previsão para esvaziar a fila (com pausas e limite diário).
    var eta: String? {
        guard !items.isEmpty else { return nil }
        let n = Double(items.count)
        let secs = n * 35 + floor(n / Double(longPauseEvery)) * 180
        let todayLeft = max(0, dailyLimit - doneToday)
        if items.count > todayLeft {
            let days = Int(ceil(Double(items.count - todayLeft) / Double(dailyLimit)))
            return "\(days + 1) dias (até \(dailyLimit) por dia)"
        }
        return "~" + Duration.seconds(secs).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    // MARK: - Fila

    func enqueue(_ username: String, _ kind: Kind) {
        enqueue([username], kind)
    }

    /// Lote: entra tudo na fila (sem repetir) e vai sendo feito aos poucos.
    func enqueue(_ usernames: [String], _ kind: Kind) {
        var added = false
        for u in usernames where running != u && !items.contains(where: { $0.username == u }) {
            failed[u] = nil
            items.append(Item(username: u, kind: kind, addedAt: Date()))
            added = true
        }
        guard added else { return }
        if state == .needsLogin { state = .idle }
        persist()
        kick()
    }

    func cancel(_ username: String) {
        items.removeAll { $0.username == username }
        persist()
    }

    func cancelAll() {
        items.removeAll()
        persist()
    }

    func clearFailed() {
        failed.removeAll()
        persist()
    }

    func retryFailed() {
        let names = failed.keys.sorted()
        failed.removeAll()
        enqueue(names, .unfollow)
    }

    func setPaused(_ p: Bool) {
        paused = p
        persist()
        if p {
            loop?.cancel(); loop = nil
            running = nil
            state = .paused
        } else {
            state = .idle
            kick()
        }
    }

    /// Ignora a janela de espera e tenta agora (por sua conta e risco).
    func resumeNow() {
        blockedUntil = nil
        paused = false
        if case .cooling = state { state = .idle }
        if case .dailyLimit = state { state = .idle }
        if state == .needsLogin { state = .idle }
        loop?.cancel(); loop = nil
        persist()
        kick()
    }

    // MARK: - Laço

    private func kick() {
        guard loop == nil else { return }
        if paused { state = .paused; return }
        guard !items.isEmpty else { state = .idle; return }
        loopID += 1
        let id = loopID
        loop = Task { [weak self] in
            await self?.run()
            if self?.loopID == id { self?.loop = nil }
        }
    }

    private func run() async {
        while !Task.isCancelled {
            if paused { state = .paused; return }
            guard let item = items.first else { state = .idle; return }

            // Janela de espera depois de um bloqueio.
            if let until = blockedUntil, until > Date() {
                state = .cooling(until)
                try? await Task.sleep(for: .seconds(until.timeIntervalSinceNow))
                if Task.isCancelled { return }
                blockedUntil = nil
                persist()
                IGDirectDownloader.log("AÇÃO fila: janela de espera terminou, retomando")
                continue
            }

            // Limite diário: espera virar o dia.
            rollDay()
            if doneToday >= dailyLimit {
                let midnight = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400)).addingTimeInterval(Double.random(in: 300...1800))
                state = .dailyLimit(midnight)
                try? await Task.sleep(for: .seconds(midnight.timeIntervalSinceNow))
                if Task.isCancelled { return }
                continue
            }

            // Espaçamento.
            if let last = lastActionAt {
                var wait = Double.random(in: gap)
                if sessionDone > 0 && sessionDone % longPauseEvery == 0 { wait = Double.random(in: longPause) }
                let remaining = wait - Date().timeIntervalSince(last)
                if remaining > 0 {
                    state = .waiting(Date().addingTimeInterval(remaining))
                    try? await Task.sleep(for: .seconds(remaining))
                    if Task.isCancelled { return }
                }
            }
            guard items.first == item else { continue } // a fila mudou enquanto esperava

            state = .running
            running = item.username
            do {
                try await perform(item.username, item.kind)
                items.removeAll { $0.username == item.username }
                done[item.username] = Done(kind: item.kind, at: Date())
                saveDone()
                doneToday += 1
                sessionDone += 1
                consecutiveFailures = 0
                // Um dia inteiro sem bloqueio: as próximas janelas voltam a ser curtas.
                if let b = lastBlockAt, Date().timeIntervalSince(b) > 86_400 { strikes = 0 }
                UserDefaults.standard.set(doneToday, forKey: "igActionCount")
            } catch let e as IGActionError {
                running = nil
                switch e.kind {
                case .login:
                    state = .needsLogin
                    persist()
                    lastActionAt = Date()
                    return
                case .blocked:
                    block(e.message)
                case .normal:
                    consecutiveFailures += 1
                    if var it = items.first, it.username == item.username {
                        it.attempts += 1
                        it.lastError = e.message
                        items.removeFirst()
                        // Até 2 tentativas; depois vai para "falharam".
                        if it.attempts >= 2 { failed[it.username] = e.message } else { items.append(it) }
                    }
                    // Várias falhas seguidas costumam ser bloqueio silencioso.
                    if consecutiveFailures >= 3 {
                        block("3 ações seguidas falharam: \(e.message)")
                    }
                }
            } catch {
                if Task.isCancelled { running = nil; return }
                consecutiveFailures += 1
            }
            running = nil
            lastActionAt = Date()
            persist()
        }
    }

    /// Para e agenda a próxima janela: 3 h → 8 h → 24 h.
    private func block(_ reason: String) {
        strikes += 1
        consecutiveFailures = 0
        let hours: Double = strikes <= 1 ? 3 : (strikes == 2 ? 8 : 24)
        let until = Date().addingTimeInterval(hours * 3600 + Double.random(in: 0...1200))
        blockedUntil = until
        lastBlockAt = Date()
        lastBlockReason = reason
        state = .cooling(until)
        IGDirectDownloader.log("AÇÃO fila: bloqueio (\(reason)) · volto em \(Int(hours)) h")
        persist()
    }

    // MARK: - Persistência e limite

    private func persist() {
        let p = Persisted(items: items, failed: failed, paused: paused, blockedUntil: blockedUntil,
                          strikes: strikes, lastBlockAt: lastBlockAt, lastBlockReason: lastBlockReason)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(p) { try? data.write(to: stateURL, options: .atomic) }
    }

    private func saveDone() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(done) { try? data.write(to: doneURL, options: .atomic) }
    }

    private func rollDay() {
        let today = Date().formatted(.iso8601.year().month().day())
        let d = UserDefaults.standard
        if d.string(forKey: "igActionDay") != today {
            d.set(today, forKey: "igActionDay"); d.set(0, forKey: "igActionCount")
        }
        doneToday = d.integer(forKey: "igActionCount")
    }

    // MARK: - Clicando no site (como você faria)

    /// WebView própria (tamanho de janela real, invisível) para abrir o perfil e clicar.
    let webView: WKWebView = {
        let w = IGWeb.makeWebView()
        w.frame = CGRect(x: 0, y: 0, width: 1100, height: 850)
        return w
    }()
    private lazy var nav = IGNavWaiter(webView)

    private static let helpersJS = """
    const norm = (s) => (s || '').trim().split('\\n')[0].trim().toLowerCase();
    const buttons = (root) => [...(root || document).querySelectorAll('button, div[role="button"]')]
        .filter(b => b.offsetParent !== null);
    const find = (labels, root) => buttons(root).find(b => labels.includes(norm(b.innerText)));
    const FOLLOWING = ['following', 'seguindo', 'requested', 'solicitado'];
    const FOLLOW = ['follow', 'seguir', 'follow back', 'seguir de volta'];
    const UNFOLLOW = ['unfollow', 'deixar de seguir'];
    const sample = () => buttons().slice(0, 25).map(b => norm(b.innerText)).filter(t => t).join(' | ');
    const blockedNotice = () => /try again later|tente novamente mais tarde|we restrict certain activity|restringimos determinadas|action blocked|ação bloqueada|you.re temporarily blocked|bloqueado temporariamente/i
        .test(document.body ? document.body.innerText : '');
    """

    private func js(_ body: String) async throws -> String {
        let r = try await webView.callAsyncJavaScript(Self.helpersJS + body, arguments: [:], contentWorld: .page)
        return r as? String ?? ""
    }

    /// Repete até o JS devolver algo diferente de "wait" (ou estourar o tempo).
    private func poll(_ body: String, timeout: Double = 12) async throws -> String {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            let r = try await js(body)
            if r != "wait" { return r }
            try await Task.sleep(for: .milliseconds(400))
        }
        return "timeout"
    }

    private func perform(_ username: String, _ kind: Kind) async throws {
        guard await IGWeb.loggedUserID() != nil else { throw IGActionError("Entre no Instagram (em Importar) primeiro.", halts: true) }
        guard let enc = username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://www.instagram.com/\(enc)/") else { throw IGActionError("@ inválido") }

        try await nav.load(url)
        if webView.url?.path.contains("/accounts/login") == true { throw IGActionError("Sessão expirada. Entre no Instagram de novo.", halts: true) }
        // Espera o cabeçalho do perfil com o botão de seguir aparecer.
        let state = try await poll("""
            if (find(FOLLOWING)) return 'following';
            if (find(FOLLOW)) return 'notfollowing';
            return 'wait';
        """)
        IGDirectDownloader.log("AÇÃO \(kind.rawValue) @\(username) · estado inicial: \(state)")
        if state == "timeout" {
            let seen = (try? await js("return sample();")) ?? ""
            IGDirectDownloader.log("AÇÃO @\(username) · botões vistos: \(seen)")
            throw IGActionError("Não achei o botão Seguir/Seguindo no perfil. Pode ser bloqueio, conta sumida ou mudança no site.")
        }
        try await Task.sleep(for: .milliseconds(Int.random(in: 700...1500)))

        switch kind {
        case .unfollow:
            if state == "notfollowing" { return } // já não segue: nada a fazer
            _ = try await js("const b = find(FOLLOWING); b.click(); return 'ok';")
            // Confirmação do Instagram (diálogo "Deixar de seguir").
            let confirm = try await poll("""
                const d = document.querySelector('[role="dialog"]') || document;
                const b = find(UNFOLLOW, d);
                if (!b) return 'wait';
                b.click(); return 'clicked';
            """, timeout: 8)
            if confirm == "timeout" {
                let seen = (try? await js("return sample();")) ?? ""
                IGDirectDownloader.log("AÇÃO @\(username) · sem diálogo; botões: \(seen)")
                throw IGActionError("O Instagram não mostrou a confirmação de deixar de seguir.")
            }
            let done = try await poll("if (blockedNotice()) return 'blocked'; return find(FOLLOW) ? 'ok' : 'wait';", timeout: 10)
            if done == "blocked" { throw IGActionError(blocked: "O Instagram mostrou \"tente novamente mais tarde\".") }
            guard done == "ok" else { throw IGActionError("Cliquei em deixar de seguir, mas o botão não virou \"Seguir\". Confira no perfil.") }
        case .follow:
            if state == "following" { return }
            _ = try await js("const b = find(FOLLOW); b.click(); return 'ok';")
            let done = try await poll("if (blockedNotice()) return 'blocked'; return find(FOLLOWING) ? 'ok' : 'wait';", timeout: 10)
            if done == "blocked" { throw IGActionError(blocked: "O Instagram mostrou \"tente novamente mais tarde\".") }
            guard done == "ok" else { throw IGActionError("Cliquei em seguir, mas o botão não virou \"Seguindo\". Confira no perfil.") }
        }
        IGDirectDownloader.log("AÇÃO \(kind.rawValue) @\(username) → ok")
    }

}

struct IGActionError: Error {
    enum Kind { case normal, blocked, login }
    let message: String
    let kind: Kind
    var haltsQueue: Bool { kind != .normal }
    init(_ m: String, halts: Bool = false) { message = m; kind = halts ? .login : .normal }
    init(blocked m: String) { message = m; kind = .blocked }
}

// MARK: - Botão

/// "Deixar de seguir" (2 cliques) ou "Seguir de volta", com estado da fila.
struct IGFollowButton: View {
    let username: String
    /// Você segue esta conta hoje (pela última listagem)?
    let youFollow: Bool
    var compact = false
    /// Data da última listagem (ações anteriores a ela já estão refletidas).
    var since: Date? = nil
    @ObservedObject private var q = IGActionQueue.shared
    @State private var confirming = false

    var body: some View {
        Group {
            switch q.status(username) {
            case .running:
                pill { ProgressView().controlSize(.mini); Text(youFollow ? "Deixando…" : "Seguindo…") }
                    .foregroundStyle(.secondary)
            case .queued(let pos):
                Button { q.cancel(username) } label: {
                    pill { Image(systemName: "clock"); Text("Na fila · \(pos)") }
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .igTip("Na fila de ações (25–45 s entre cada). Clique para tirar da fila.")
            case .failed(let msg):
                Button { q.enqueue(username, youFollow ? .unfollow : .follow) } label: {
                    pill { Image(systemName: "exclamationmark.triangle.fill"); Text("Falhou · tentar") }
                }
                .buttonStyle(.plain).foregroundStyle(.orange)
                .igTip(msg)
            case .done(let kind, let at) where since == nil || at >= since!:
                pill { Image(systemName: "checkmark"); Text(kind == .unfollow ? "Deixou de seguir" : "Seguindo") }
                    .foregroundStyle(kind == .unfollow ? Color.secondary : IGStyle.gained)
                    .igTip("Feito pelo app \(IGFmt.relative(at)). A próxima listagem confirma.")
            default:
                if youFollow { unfollowButton } else { followButton }
            }
        }
        .font(.caption.weight(.semibold))
    }

    private var unfollowButton: some View {
        Button {
            guard !IGForce.shared.consumeTap() else { return }
            if confirming {
                confirming = false
                q.enqueue(username, .unfollow)
            } else {
                withAnimation(.snappy(duration: 0.15)) { confirming = true }
                Task { try? await Task.sleep(for: .seconds(3)); withAnimation { confirming = false } }
            }
        } label: {
            pill {
                Image(systemName: confirming ? "exclamationmark.circle.fill" : "person.badge.minus")
                if !compact || confirming { Text(confirming ? "Confirmar?" : "Deixar de seguir") }
            }
            .foregroundStyle(confirming ? Color.white : IGStyle.lost)
            .background(Capsule().fill(confirming ? IGStyle.lost : IGStyle.lost.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .igForce { confirming = false; q.enqueue(username, .unfollow) }
        .igTip(confirming ? "Clique de novo para confirmar" : "Deixar de seguir @\(username) · clique 2x ou Force Touch")
    }

    private var followButton: some View {
        Button { if !IGForce.shared.consumeTap() { q.enqueue(username, .follow) } } label: {
            pill {
                Image(systemName: "person.badge.plus")
                if !compact { Text("Seguir de volta") }
            }
            .foregroundStyle(.white)
            .background(Capsule().fill(IGStyle.gradient))
        }
        .buttonStyle(.plain)
        .igTip("Seguir @\(username)")
    }

    private func pill<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 4) { c() }
            .lineLimit(1)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .contentShape(Capsule())
    }
}

/// Espera a navegação da WebView terminar.
@MainActor
final class IGNavWaiter: NSObject, WKNavigationDelegate {
    private let web: WKWebView
    private var cont: CheckedContinuation<Void, Error>?

    init(_ web: WKWebView) {
        self.web = web
        super.init()
        web.navigationDelegate = self
    }

    func load(_ url: URL) async throws {
        cont?.resume(throwing: CancellationError())
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            cont = c
            web.load(URLRequest(url: url))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in cont?.resume(); cont = nil }
    }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in cont?.resume(throwing: IGActionError("Não consegui abrir o perfil.")); cont = nil }
    }
    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in cont?.resume(throwing: IGActionError("Não consegui abrir o perfil.")); cont = nil }
    }
}

// MARK: - Pílula + painel da fila

struct IGActionQueuePill: View {
    @ObservedObject private var q = IGActionQueue.shared
    @State private var open = false

    var body: some View {
        if !q.items.isEmpty || q.running != nil || isAlert {
            Button { open.toggle() } label: {
                HStack(spacing: 7) {
                    icon
                    Text(text).lineLimit(1).monospacedDigit()
                    Image(systemName: "chevron.down").font(.caption2.bold()).opacity(0.5)
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(isAlert ? IGStyle.lost.opacity(0.5) : Color.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $open, arrowEdge: .bottom) { IGActionQueuePanel() }
        }
    }

    private var isAlert: Bool {
        switch q.state { case .cooling, .needsLogin: return true; default: return false }
    }

    private var text: String {
        let n = q.items.count
        switch q.state {
        case .running: return "Deixando de seguir @\(q.running ?? "") · \(n) na fila"
        case .waiting(let d): return "Fila: \(n) · próxima \(d.formatted(.dateTime.hour().minute().second()))"
        case .paused: return "Fila pausada · \(n)"
        case .cooling(let d): return "Instagram barrou · volto \(IGFmt.relative(d))"
        case .dailyLimit: return "Limite de hoje · \(n) para amanhã"
        case .needsLogin: return "Fila parada · entre no Instagram"
        case .idle: return "Fila: \(n)"
        }
    }

    @ViewBuilder private var icon: some View {
        switch q.state {
        case .running: ProgressView().controlSize(.mini)
        case .waiting: Image(systemName: "person.badge.minus").foregroundStyle(IGStyle.lost)
        case .paused: Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
        case .cooling: Image(systemName: "hand.raised.fill").foregroundStyle(IGStyle.lost)
        case .dailyLimit: Image(systemName: "moon.zzz.fill").foregroundStyle(.indigo)
        case .needsLogin: Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.red)
        case .idle: Image(systemName: "list.bullet").foregroundStyle(.secondary)
        }
    }
}

struct IGActionQueuePanel: View {
    @ObservedObject private var q = IGActionQueue.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(IGStyle.lost.gradient).frame(width: 38, height: 38)
                    Image(systemName: "person.2.slash.fill").foregroundStyle(.white).font(.system(size: 15, weight: .semibold))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fila de ações").font(.headline)
                    Text(stateLine).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }

            if case .cooling(let until) = q.state {
                VStack(alignment: .leading, spacing: 6) {
                    Label("O Instagram começou a barrar", systemImage: "hand.raised.fill").font(.callout.bold()).foregroundStyle(IGStyle.lost)
                    if let r = q.lastBlockReason { Text(r).font(.caption).foregroundStyle(.secondary) }
                    Text("Parei para proteger a conta. Volto sozinho às \(until.formatted(date: .omitted, time: .shortened)) (\(IGFmt.relative(until))). As próximas esperas aumentam: 3 h → 8 h → 24 h.")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    Button("Tentar agora mesmo assim") { q.resumeNow() }.buttonStyle(.link).font(.caption)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(IGStyle.lost.opacity(0.08)))
            }

            HStack(alignment: .firstTextBaseline) {
                Text("\(q.doneToday)").font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                Text("de \(q.dailyLimit) hoje").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if let eta = q.eta { Label(eta, systemImage: "clock").font(.caption).foregroundStyle(.secondary) }
            }
            ProgressView(value: Double(min(q.doneToday, q.dailyLimit)), total: Double(q.dailyLimit)).tint(IGStyle.lost)

            HStack(spacing: 8) {
                if q.state == .paused {
                    Button { q.setPaused(false) } label: { Label("Retomar", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(IGStyle.magenta)
                } else {
                    Button { q.setPaused(true) } label: { Label("Pausar", systemImage: "pause.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(.orange)
                        .disabled(q.items.isEmpty)
                }
                Button(role: .destructive) { q.cancelAll() } label: { Label("Esvaziar fila", systemImage: "trash").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).disabled(q.items.isEmpty)
            }
            .controlSize(.large)

            HStack {
                Text("Limite por dia").font(.callout)
                Spacer()
                Stepper(value: Binding(get: { q.dailyLimit }, set: { q.dailyLimit = $0 }), in: 10...150, step: 10) {
                    Text("\(q.dailyLimit)").monospacedDigit().font(.callout.bold())
                }.fixedSize()
            }
            .igTip("Mais alto termina antes, mas aumenta a chance de o Instagram barrar. 60 é um bom equilíbrio.")

            if !q.items.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("NA FILA · \(q.items.count)").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(q.items) { it in
                                HStack(spacing: 8) {
                                    IGAvatar(username: it.username, size: 22, hoverCard: false)
                                    Text("@\(it.username)").font(.caption).lineLimit(1)
                                    if it.attempts > 0 {
                                        Image(systemName: "arrow.clockwise").font(.caption2).foregroundStyle(.orange)
                                            .igTip(it.lastError ?? "Nova tentativa")
                                    }
                                    Spacer()
                                    Text(it.kind == .unfollow ? "deixar" : "seguir").font(.caption2).foregroundStyle(.secondary)
                                    Button { q.cancel(it.username) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                                        .buttonStyle(.plain).igTip("Tirar da fila")
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .frame(maxHeight: 180)
                }
            }

            if !q.failed.isEmpty {
                HStack {
                    Label("\(q.failed.count) falharam", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button("Tentar de novo") { q.retryFailed() }.buttonStyle(.link).font(.caption)
                    Button("Limpar") { q.clearFailed() }.buttonStyle(.link).font(.caption)
                }
            }

            Divider()
            Text("Uma conta por vez, clicando nos botões do próprio site, com 25–45 s entre cada e pausa de 2–4 min a cada 10. A fila fica salva: fechar o app não perde nada.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 360)
    }

    private var stateLine: String {
        switch q.state {
        case .idle: return q.items.isEmpty ? "Vazia" : "Pronta"
        case .running: return "Agora: @\(q.running ?? "")"
        case .waiting(let d): return "Próxima às \(d.formatted(.dateTime.hour().minute().second()))"
        case .paused: return "Pausada"
        case .cooling(let d): return "Esperando até \(d.formatted(date: .omitted, time: .shortened))"
        case .dailyLimit(let d): return "Limite diário · volta \(IGFmt.relative(d))"
        case .needsLogin: return "Precisa entrar no Instagram (em Importar)"
        }
    }
}
