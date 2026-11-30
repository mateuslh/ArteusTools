import Foundation
import SwiftUI
import WebKit

/// Completa foto, nome, bio e contagens das contas que vieram sem isso (exports do
/// Instagram), consultando um perfil por vez em segundo plano enquanto você usa o app.
///
/// Usa a sua sessão do instagram.com, de dentro da própria página (como o site faz
/// ao abrir um perfil). Por isso vai devagar, de propósito:
/// - uma consulta por vez, 3–6 s entre elas, pausa longa a cada 15;
/// - limite diário; nunca repete um perfil já consultado;
/// - quem está visível na tela vai na frente da fila;
/// - pausa sozinho enquanto um download de listas está rodando;
/// - se o Instagram pedir calma, espera 10 → 20 → 40 min e, depois disso, para no dia.
@MainActor
final class IGProfileFetcher: NSObject, ObservableObject, WKNavigationDelegate {
    static let shared = IGProfileFetcher()

    enum State: Equatable {
        case idle            // nada na fila
        case running
        case paused          // pelo usuário
        case waitingDownload // download de listas em andamento
        case cooling(Date)   // Instagram pediu calma; volta nesta hora
        case dailyLimit
        case needsLogin
        case stopped         // cancelado pelo usuário: só volta quando ele mandar
        case broken          // as páginas vieram sem dados várias vezes seguidas: parou por segurança
    }

    struct Recent: Identifiable, Equatable {
        enum Outcome { case found, unavailable, blocked, failed }
        let username: String
        let outcome: Outcome
        let at: Date
        var id: String { "\(username)|\(at.timeIntervalSince1970)" }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var current: String?
    @Published private(set) var doneToday = 0
    @Published private(set) var remaining = 0
    /// Pendências desde o último sync (sem contar a renovação de perfis antigos).
    @Published private(set) var pendingCount = 0
    @Published private(set) var recent: [Recent] = []
    @Published private(set) var sessionFound = 0
    @Published private(set) var sessionUnavailable = 0
    @Published private(set) var sessionBlocked = 0

    /// Máximo de consultas por dia (ajustável na central; padrão 200).
    var dailyLimit: Int {
        get { let v = UserDefaults.standard.integer(forKey: "igProfileFetchLimit"); return v > 0 ? v : 200 }
        set {
            UserDefaults.standard.set(min(500, max(25, newValue)), forKey: "igProfileFetchLimit")
            objectWillChange.send()
            if state == .dailyLimit && doneToday < dailyLimit { state = .idle; kick() }
        }
    }

    /// Previsão para esvaziar a fila (considerando o limite diário).
    var eta: String? {
        let todo = min(remaining, max(0, dailyLimit - doneToday))
        guard todo > 0 else { return nil }
        let secs = Double(todo) * 4.5 + Double(todo / longPauseEvery) * 30
        let left = remaining > todo ? " hoje (o resto nos próximos dias)" : ""
        return "~" + Duration.seconds(secs).formatted(.units(allowed: [.hours, .minutes], width: .narrow)) + left
    }
    private let gap: ClosedRange<Double> = 3...6
    private let longPause: ClosedRange<Double> = 20...40
    private let longPauseEvery = 15

    /// Hospedada (invisível) na tela do Instagram, para o JS rodar normalmente.
    let webView = IGWeb.makeWebView()
    private var pageReady = false
    private var loadContinuation: CheckedContinuation<Void, Error>?

    private var priority: [String] = []      // visíveis agora (último pedido primeiro)
    private var background: [String] = []    // o resto, em ordem de importância
    private var queued: Set<String> = []
    private var detailed: Set<String> = []   // fichas abertas: buscar mesmo se já tem foto
    /// Quem saiu dos seus seguidores: verificar se existe / te bloqueou (desde quando saiu).
    private var statusDue: [String: Date] = [:]
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var loop: Task<Void, Never>?
    private var lastBackground: [String] = []
    private var lastStatusDue: [String: Date] = [:]

    private func wanted(_ u: String) -> Bool {
        let dir = IGProfileDirectory.shared
        if detailed.contains(u) { return dir.needsDetails(u) }
        if dir.needsLookup(u) { return true }
        if let due = statusDue[u] { return dir.needsStatus(u, since: due) }
        if refresh.contains(u) { return dir.isStale(u) }
        return false
    }

    /// Perfis com dados velhos, renovados devagar depois das pendências.
    private var refresh: Set<String> = []
    private var loopID = 0
    private var sessionCount = 0
    private var strikes = 0

    /// Ligado pelo downloader de listas enquanto ele roda.
    var downloadActive = false {
        didSet { if !downloadActive { kick() } }
    }

    var isPausedByUser: Bool {
        get { UserDefaults.standard.bool(forKey: "igProfileFetchPaused") }
        set {
            UserDefaults.standard.set(newValue, forKey: "igProfileFetchPaused")
            if newValue { state = .paused } else { kick() }
            objectWillChange.send()
        }
    }

    private override init() {
        super.init()
        webView.navigationDelegate = self
        loadDailyCount()
    }

    // MARK: - Fila

    /// Contas que faltam completar, mais importantes primeiro.
    func setBackground(_ usernames: [String], statusDue due: [String: Date] = [:]) {
        lastBackground = usernames
        lastStatusDue = due
        statusDue = due
        guard state != .stopped, state != .broken else { return }
        let dir = IGProfileDirectory.shared
        let pending = usernames.filter { wanted($0) }
        // Depois das pendências: os mais desatualizados primeiro, aos poucos.
        let stale = usernames.filter { !pending.contains($0) && dir.isStale($0) }
            .sorted { (dir.profile($0)?.checkedAt ?? .distantPast) < (dir.profile($1)?.checkedAt ?? .distantPast) }
        refresh = Set(stale)
        background = pending + stale
        pendingCount = pending.count
        queued = Set(priority).union(background)
        updateRemaining()
        kick()
    }

    /// Avatar visível: espera (com cancelamento) até o perfil ser consultado.
    /// Volta na hora se não há o que buscar ou se a busca está parada.
    func ensure(_ username: String, details: Bool = false) async {
        let dir = IGProfileDirectory.shared
        guard details ? dir.needsDetails(username) : dir.needsLookup(username) else { return }
        // Cancelada: só a ficha aberta (pedido explícito) ainda consulta.
        guard state != .stopped || details else { return }
        if details { detailed.insert(username) }
        priority.removeAll { $0 == username }
        priority.append(username)
        queued.insert(username)
        updateRemaining()
        kick()
        guard canRun else { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { c in waiters[username, default: []].append(c) }
        } onCancel: {
            Task { @MainActor [weak self] in self?.leftScreen(username) }
        }
    }

    /// Saiu da tela antes da vez: perde a prioridade (continua no fundo, se faltar).
    private func leftScreen(_ username: String) {
        priority.removeAll { $0 == username }
        detailed.remove(username)
        if !background.contains(username) { queued.remove(username) }
        resume(username)
        updateRemaining()
    }

    private func resume(_ username: String) {
        waiters.removeValue(forKey: username)?.forEach { $0.resume() }
    }

    private func resumeAll() {
        let all = waiters; waiters = [:]
        all.values.flatMap { $0 }.forEach { $0.resume() }
    }

    private func next() -> String? {
        while let u = priority.popLast() ?? (background.isEmpty ? nil : background.removeFirst()) {
            if wanted(u) { return u }
            queued.remove(u); detailed.remove(u); resume(u)
        }
        return nil
    }

    private func updateRemaining() { remaining = queued.count }

    private var canRun: Bool {
        if case .cooling = state { return false }
        return !isPausedByUser && state != .dailyLimit && state != .needsLogin && state != .broken
    }

    // MARK: - Controles

    /// Cancela tudo: para agora, esvazia a fila e não volta sozinha.
    func cancel() {
        loop?.cancel()
        loop = nil
        webView.evaluateJavaScript("window.__arteusImportAbort?.abort()", completionHandler: nil)
        priority = []; background = []; queued = []; detailed = []
        resumeAll()
        current = nil
        updateRemaining()
        state = .stopped
    }

    /// Depois de cancelar ou pausar: recomeça com a fila completa.
    func restart() {
        if isPausedByUser { UserDefaults.standard.set(false, forKey: "igProfileFetchPaused") }
        if state == .stopped || state == .needsLogin || state == .broken { state = .idle; parseFailures = 0 }
        if case .cooling = state { state = .idle; loop?.cancel(); loop = nil }
        objectWillChange.send()
        setBackground(lastBackground, statusDue: lastStatusDue)
    }

    /// Perfis "não encontrados" voltam para a fila (ex.: a pessoa reativou a conta).
    func retryUnavailable() {
        let dir = IGProfileDirectory.shared
        let names = dir.profiles.values.filter { $0.unavailable == true }.map(\.username)
        for u in names { dir.clearUnavailable(u) }
        restart()
    }

    private func record(_ u: String, _ outcome: Recent.Outcome) {
        recent.insert(Recent(username: u, outcome: outcome, at: Date()), at: 0)
        if recent.count > 12 { recent.removeLast(recent.count - 12) }
        switch outcome {
        case .found: sessionFound += 1
        case .unavailable: sessionUnavailable += 1
        case .blocked: sessionBlocked += 1
        case .failed: break
        }
    }

    // MARK: - Laço

    private func kick() {
        guard loop == nil else { return }
        if isPausedByUser { state = .paused; resumeAll(); return }
        guard state != .stopped, state != .broken else { return }
        guard !queued.isEmpty else { state = .idle; return }
        loopID += 1
        let id = loopID
        loop = Task { [weak self] in
            await self?.run()
            // Só limpa se ainda for o laço atual (cancelar + retomar rápido cria outro).
            if self?.loopID == id { self?.loop = nil }
        }
    }

    private func run() async {
        guard await IGWeb.loggedUserID() != nil else { state = .needsLogin; resumeAll(); return }
        var last: Date?
        while !Task.isCancelled {
            if isPausedByUser { state = .paused; resumeAll(); return }
            rollDay()
            if doneToday >= dailyLimit { state = .dailyLimit; resumeAll(); return }
            if downloadActive {
                state = .waitingDownload
                resumeAll()
                try? await Task.sleep(for: .seconds(5))
                continue
            }
            guard let u = next() else { state = .idle; current = nil; return }
            state = .running

            // Espaçamento proativo.
            if let last {
                var wait = Double.random(in: gap) - Date().timeIntervalSince(last)
                if sessionCount > 0 && sessionCount % longPauseEvery == 0 { wait = max(wait, Double.random(in: longPause)) }
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            }
            current = u
            do {
                try await ensurePage()
                if Task.isCancelled { return }
                try await lookup(u)
                strikes = 0
            } catch is CancellationError {
                return
            } catch is IGFetchBroken {
                state = .broken; requeue(u); resumeAll(); current = nil; return
            } catch IGDirectError.sessionExpired, IGDirectError.notLoggedIn {
                state = .needsLogin; requeue(u); resumeAll(); current = nil; return
            } catch IGDirectError.rateLimited {
                strikes += 1
                requeue(u)
                resumeAll()
                if strikes > 3 { state = .dailyLimit; current = nil; return }
                let minutes = 10 * pow(2, Double(strikes - 1))
                state = .cooling(Date().addingTimeInterval(minutes * 60))
                current = nil
                try? await Task.sleep(for: .seconds(minutes * 60))
                state = .running
            } catch {
                if Task.isCancelled { return }
                // Erro pontual (rede etc.): não insiste neste perfil agora.
                IGDirectDownloader.log("Perfil @\(u): \(error.localizedDescription)")
                record(u, .failed)
            }
            if Task.isCancelled { return }
            last = Date()
            sessionCount += 1
            queued.remove(u); detailed.remove(u)
            resume(u)
            updateRemaining()
            current = nil
        }
    }

    private func requeue(_ u: String) {
        background.insert(u, at: 0)
    }

    // MARK: - Consulta

    /// Lê a página do perfil (o mesmo HTML que o navegador recebe ao abrir
    /// instagram.com/usuario/) e extrai as meta tags: nome, foto, contagens e bio.
    private static let pageJS = """
    const controller = new AbortController();
    window.__arteusImportAbort = controller;
    const timeout = setTimeout(() => controller.abort(), 45000);
    try {
        const r = await fetch(url, { credentials: 'include', signal: controller.signal,
                                     headers: { 'Accept': 'text/html,application/xhtml+xml' } });
        const html = await r.text();
        const doc = new DOMParser().parseFromString(html, 'text/html');
        const meta = (n) => (doc.querySelector(`meta[property="${n}"]`) || doc.querySelector(`meta[name="${n}"]`))?.content || '';
        return { status: r.status, url: r.url, title: doc.title || '',
                 ogTitle: meta('og:title'), ogDesc: meta('og:description'), ogImage: meta('og:image'),
                 desc: meta('description'), head: html.slice(0, 300),
                 errorPage: /httpErrorPage|PolarisErrorRoot|this page isn.t available|página não está disponível/i.test(html),
                 mentions: html.includes('"' + user + '"'), size: html.length,
                 pk: (html.match(/"profile_id":"(\\d+)"/) || html.match(/"page_id":"profilePage_(\\d+)"/) || [])[1] || '' };
    } finally {
        clearTimeout(timeout);
        if (window.__arteusImportAbort === controller) delete window.__arteusImportAbort;
    }
    """

    /// Falhas seguidas de leitura (página veio sem os dados). Passou do limite: para e avisa.
    private var parseFailures = 0

    private func lookup(_ username: String) async throws {
        guard let enc = username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return }
        let r = try await webView.callAsyncJavaScript(
            Self.pageJS, arguments: ["url": "https://www.instagram.com/\(enc)/", "user": username], contentWorld: .page
        ) as? [String: Any]
        func str(_ k: String) -> String { r?[k] as? String ?? "" }
        let code = (r?["status"] as? NSNumber)?.intValue ?? 0
        countOne()

        if str("url").contains("/accounts/login") || str("url").contains("/challenge") {
            pageReady = false
            throw IGDirectError.sessionExpired
        }
        if code == 429 { throw IGDirectError.rateLimited("429") }

        // 1) A sua conta vê o perfil: existe e não te bloqueou.
        if code == 200, var profile = IGProfilePage.parse(username: username, ogTitle: str("ogTitle"),
                                                          ogDesc: str("ogDesc"), ogImage: str("ogImage"), desc: str("desc")) {
            if !str("pk").isEmpty { profile.pk = str("pk") }
            parseFailures = 0
            IGDirectDownloader.log("PERFIL @\(username) → ok")
            IGProfileDirectory.shared.upsert(profile)
            record(username, .found)
            return
        }

        // 2) A sua conta não vê. Pergunta como um visitante sem login (prévia de link).
        let anon = await IGAnonymousProfile.fetch(username)
        switch anon {
        case .exists(let profile):
            // Só é bloqueio se a sua sessão estiver saudável (senão é só a sessão que caiu).
            guard try await sessionHealthy() else {
                pageReady = false
                throw IGDirectError.sessionExpired
            }
            parseFailures = 0
            IGDirectDownloader.log("PERFIL @\(username) → visível sem login, invisível para você: provável bloqueio")
            IGProfileDirectory.shared.markBlocked(profile)
            record(username, .blocked)
        case .missing:
            guard await IGAnonymousProfile.controlWorks() else {
                // A verificação sem login não está funcionando: não conclui nada.
                parseFailures += 1
                record(username, .failed)
                if parseFailures >= 5 { throw IGFetchBroken() }
                return
            }
            parseFailures = 0
            IGDirectDownloader.log("PERFIL @\(username) → não existe (nem com nem sem login)")
            IGProfileDirectory.shared.markUnavailable(username)
            record(username, .unavailable)
        case .unknown(let why):
            parseFailures += 1
            IGDirectDownloader.log("PERFIL @\(username) → inconclusivo (\(why))")
            record(username, .failed)
            if parseFailures >= 5 { throw IGFetchBroken() }
        }
    }

    /// Confere se a sua sessão enxerga um perfil que com certeza existe (cache de 10 min).
    private var healthyAt: Date?
    private func sessionHealthy() async throws -> Bool {
        if let h = healthyAt, Date().timeIntervalSince(h) < 600 { return true }
        try? await Task.sleep(for: .seconds(Double.random(in: 2...4)))
        let r = try await webView.callAsyncJavaScript(
            Self.pageJS, arguments: ["url": "https://www.instagram.com/instagram/", "user": "instagram"], contentWorld: .page
        ) as? [String: Any]
        let ok = IGProfilePage.parse(username: "instagram", ogTitle: r?["ogTitle"] as? String ?? "",
                                     ogDesc: r?["ogDesc"] as? String ?? "", ogImage: "", desc: "") != nil
        if ok { healthyAt = Date() }
        return ok
    }

    // MARK: - Limite diário

    private func loadDailyCount() {
        rollDay()
        doneToday = UserDefaults.standard.integer(forKey: "igProfileFetchCount")
    }

    private func rollDay() {
        let today = Date().formatted(.iso8601.year().month().day())
        let d = UserDefaults.standard
        if d.string(forKey: "igProfileFetchDay") != today {
            d.set(today, forKey: "igProfileFetchDay")
            d.set(0, forKey: "igProfileFetchCount")
            doneToday = 0
            if state == .dailyLimit { state = .idle }
            strikes = 0
        }
    }

    private func countOne() {
        doneToday += 1
        UserDefaults.standard.set(doneToday, forKey: "igProfileFetchCount")
    }

    // MARK: - Página do instagram.com

    /// Página do instagram.com pronta na WebView (usada também pelas ações seguir/deixar de seguir).
    func preparePage() async throws { try await ensurePage() }

    private func ensurePage() async throws {
        guard !pageReady else { return }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            loadContinuation = c
            webView.load(URLRequest(url: URL(string: "https://www.instagram.com/")!))
        }
        if webView.url?.path.contains("/accounts/login") == true { throw IGDirectError.sessionExpired }
        // "Lendo a página" antes da primeira consulta.
        try? await Task.sleep(for: .seconds(Double.random(in: 3...6)))
        pageReady = true
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in loadContinuation?.resume(); loadContinuation = nil }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in loadContinuation?.resume(throwing: IGDirectError.pageLoad); loadContinuation = nil }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in loadContinuation?.resume(throwing: IGDirectError.pageLoad); loadContinuation = nil }
    }

    /// Depois de um login novo, tenta de novo.
    func retryAfterLogin() {
        guard state == .needsLogin else { return }
        state = .idle
        pageReady = false
        kick()
    }
}

// MARK: - Indicador + central de controle

/// Pílula discreta no topo; clicar abre a central com todos os controles.
struct IGProfileFetchPill: View {
    @ObservedObject private var f = IGProfileFetcher.shared
    @State private var open = false

    var body: some View {
        if let text = f.statusText {
                Button { open.toggle() } label: {
                    HStack(spacing: 8) {
                        f.statusIcon
                        Text(text).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2.bold()).opacity(0.5)
                    }
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
                    .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $open, arrowEdge: .bottom) { IGProfileFetchPanel() }
                .help("Busca de perfis em segundo plano. Clique para ver e controlar.")
        }
    }
}

extension IGProfileFetcher {
    var statusText: String? {
        let left = remaining > 0 ? " · faltam \(remaining.formatted())" : ""
        switch state {
        case .idle: return IGWatcher.shared.changedSinceSync ? "Mudou desde o último sync" : "Tudo em dia"
        case .running: return pendingCount > 0 ? "Completando perfis\(left)" : "Renovando perfis antigos\(left)"
        case .paused: return "Busca pausada\(left)"
        case .waitingDownload: return "Busca aguardando o download"
        case .cooling(let until): return "Instagram pediu calma · volta \(until.formatted(date: .omitted, time: .shortened))"
        case .dailyLimit: return "Limite de hoje atingido\(left)"
        case .needsLogin: return "Entre no Instagram para completar perfis"
        case .stopped: return "Busca de perfis cancelada"
        case .broken: return "Busca de perfis parada · não consegui ler os perfis"
        }
    }

    @ViewBuilder var statusIcon: some View {
        switch state {
        case .running: ProgressView().controlSize(.mini)
        case .paused: Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
        case .waitingDownload: Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
        case .cooling: Image(systemName: "hourglass").foregroundStyle(.orange)
        case .dailyLimit: Image(systemName: "moon.zzz.fill").foregroundStyle(.indigo)
        case .needsLogin: Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.red)
        case .stopped: Image(systemName: "stop.circle.fill").foregroundStyle(.secondary)
        case .broken: Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
        case .idle: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }
}

struct IGProfileFetchPanel: View {
    @ObservedObject private var f = IGProfileFetcher.shared
    @ObservedObject private var dir = IGProfileDirectory.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            todayCard
            controls
            if !f.recent.isEmpty { recentList }
            Divider()
            IGWatcherSection()
            Divider()
            Text("Uma consulta por vez, 3–6 s entre elas e pausa longa a cada 15. Quem aparece na tela vai na frente. Fica parada durante downloads de listas e espera sozinha se o Instagram pedir calma. Perfis já consultados nunca são repetidos.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 360)
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(IGStyle.gradient).frame(width: 38, height: 38)
                Image(systemName: "person.crop.circle.badge.checkmark").foregroundStyle(.white).font(.system(size: 17, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Busca de perfis").font(.headline)
                HStack(spacing: 5) {
                    f.statusIcon.controlSize(.mini)
                    Text(stateLabel).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private var stateLabel: String {
        switch f.state {
        case .idle: return f.remaining == 0 ? "Tudo completo" : "Pronta"
        case .running: return f.current.map { "Consultando @\($0)…" } ?? "Rodando"
        case .paused: return "Pausada"
        case .waitingDownload: return "Aguardando o download de listas terminar"
        case .cooling(let u): return "Esperando até \(u.formatted(date: .omitted, time: .shortened))"
        case .dailyLimit: return "Limite diário atingido · continua amanhã"
        case .needsLogin: return "Precisa entrar no Instagram (em Importar)"
        case .stopped: return "Cancelada"
        case .broken: return "Parada por segurança: o Instagram devolveu páginas sem os dados do perfil"
        }
    }

    private var todayCard: some View {
        let limit = f.dailyLimit
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(f.doneToday)").font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                Text("de \(limit) hoje").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if let eta = f.eta, f.state == .running {
                    Label(eta, systemImage: "clock").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            ProgressView(value: Double(min(f.doneToday, limit)), total: Double(limit))
                .tint(IGStyle.magenta)
            HStack(spacing: 14) {
                mini("\(f.remaining.formatted())", "na fila")
                mini("\(f.sessionFound)", "completados")
                mini("\(f.sessionBlocked)", "bloquearam")
                mini("\(f.sessionUnavailable)", "sumiram")
                Spacer()
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func mini(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(.callout.bold()).monospacedDigit()
            Text(l).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                switch f.state {
                case .stopped, .needsLogin, .cooling, .broken:
                    Button { f.restart() } label: { Label("Retomar", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(IGStyle.magenta)
                default:
                    Button { f.isPausedByUser.toggle() } label: {
                        Label(f.isPausedByUser ? "Retomar" : "Pausar",
                              systemImage: f.isPausedByUser ? "play.fill" : "pause.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(f.isPausedByUser ? IGStyle.magenta : .orange)
                }
                Button(role: .destructive) { f.cancel() } label: {
                    Label("Cancelar", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(f.state == .stopped)
            }
            .controlSize(.large)
            HStack {
                Text("Limite por dia").font(.callout)
                Spacer()
                Stepper(value: Binding(get: { f.dailyLimit }, set: { f.dailyLimit = $0 }), in: 25...500, step: 25) {
                    Text("\(f.dailyLimit)").monospacedDigit().font(.callout.bold())
                }
                .fixedSize()
            }
            .help("Mais alto = termina antes, com mais tráfego. 200 é um bom equilíbrio.")
            let unavailable = dir.profiles.values.filter { $0.unavailable == true }.count
            if unavailable > 0 {
                Button("Consultar de novo os \(unavailable) não encontrados") { f.retryUnavailable() }
                    .buttonStyle(.link).font(.caption)
            }
        }
    }

    private var recentList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ÚLTIMOS").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
            ForEach(f.recent.prefix(6)) { r in
                HStack(spacing: 8) {
                    IGAvatar(username: r.username, size: 22)
                    Text("@\(r.username)").font(.caption).lineLimit(1)
                    Spacer()
                    switch r.outcome {
                    case .found: Image(systemName: "checkmark.circle.fill").foregroundStyle(IGStyle.gained)
                    case .unavailable: Image(systemName: "person.fill.questionmark").foregroundStyle(.secondary)
                    case .blocked: Image(systemName: "hand.raised.fill").foregroundStyle(IGStyle.lost)
                    case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Text(r.at.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.tertiary)
                }
                .font(.caption)
            }
        }
    }
}

struct IGFetchBroken: Error {}

/// Lê nome, foto, contagens e bio das meta tags da página do perfil.
/// Formatos (o Instagram varia o idioma):
///  og:title       "Nome (@usuario) • Instagram photos and videos"
///  og:description "1,234 Followers, 56 Following, 78 Posts - See Instagram photos and videos from Nome (@usuario)"
///                 "1.234 seguidores, 56 seguindo, 78 publicações - Veja as fotos e vídeos do Instagram de Nome (@usuario)"
///  description    "... - Nome (@usuario) on Instagram: \"bio\""
enum IGProfilePage {
    static func parse(username: String, ogTitle: String, ogDesc: String, ogImage: String, desc: String) -> IGProfile? {
        // Sem og:description com o @ certo, não é a página do perfil (login, erro, outra conta).
        let tag = "(@\(username))".lowercased()
        guard ogDesc.lowercased().contains(tag) || ogTitle.lowercased().contains(tag) else { return nil }
        let now = Date()
        var p = IGProfile(username: username, firstSeen: now, lastSeen: now)
        p.checkedAt = now
        p.statusCheckedAt = now
        p.unavailable = false
        p.blockedYou = false

        if let r = ogTitle.range(of: " (@", options: .caseInsensitive) {
            let name = ogTitle[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { p.fullName = name }
        }
        p.followerCount = number(before: ["followers", "follower", "seguidores", "seguidor"], in: ogDesc)
        p.followingCount = number(before: ["following", "seguindo"], in: ogDesc)
        p.postCount = number(before: ["posts", "post", "publicações", "publicação"], in: ogDesc)
        if !ogImage.isEmpty, ogImage.hasPrefix("http") { p.picURL = ogImage }

        for marker in ["on Instagram: \"", "no Instagram: \""] {
            if let r = desc.range(of: marker) {
                var bio = String(desc[r.upperBound...])
                if bio.hasSuffix("\"") { bio.removeLast() }
                bio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
                if !bio.isEmpty { p.biography = bio }
                break
            }
        }
        return p
    }

    /// "1,234 Followers" → 1234; "12.5K" → 12500; "1,2 mil" → 1200; "2 mi" → 2000000.
    static func number(before keywords: [String], in text: String) -> Int? {
        let lower = text.lowercased()
        for k in keywords {
            let pattern = #"([\d][\d.,]*)\s*(k|m|b|mil|mi|mi\.|bi)?\s+"# + NSRegularExpression.escapedPattern(for: k) + #"\b"#
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
                  let numR = Range(m.range(at: 1), in: lower) else { continue }
            let raw = String(lower[numR])
            let suffix = Range(m.range(at: 2), in: lower).map { String(lower[$0]) } ?? ""
            let mult: Double
            switch suffix {
            case "k", "mil": mult = 1_000
            case "m", "mi", "mi.": mult = 1_000_000
            case "b", "bi": mult = 1_000_000_000
            default: mult = 1
            }
            var digits = raw
            if mult == 1 {
                // Inteiro com separador de milhar (1,234 ou 1.234).
                digits.removeAll { $0 == "," || $0 == "." }
                return Int(digits)
            }
            // Decimal com sufixo (12.5K ou 1,2 mil).
            digits = digits.replacingOccurrences(of: ",", with: ".")
            guard let v = Double(digits) else { continue }
            return Int((v * mult).rounded())
        }
        return nil
    }
}

// MARK: - Visitante sem login (como a prévia de link do WhatsApp/iMessage)

/// Lê o perfil do jeito que um gerador de prévia de link lê: sem cookies, sem a sua
/// sessão (não é associado à sua conta). Serve para saber se o perfil existe para
/// o mundo, mesmo quando a sua conta não o vê (bloqueio).
enum IGAnonymousProfile {
    enum Result { case exists(IGProfile), missing, unknown(String) }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)"]
        return URLSession(configuration: c)
    }()

    static func fetch(_ username: String) async -> Result {
        guard let enc = username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://www.instagram.com/\(enc)/") else { return .unknown("@ inválido") }
        try? await Task.sleep(for: .milliseconds(Int.random(in: 800...1800)))
        guard let (data, resp) = try? await session.data(from: url) else { return .unknown("rede") }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return .missing }
        guard code == 200, let html = String(data: data, encoding: .utf8) else { return .unknown("HTTP \(code)") }
        func meta(_ prop: String) -> String {
            for attr in ["property", "name"] {
                let pattern = "<meta[^>]+\(attr)=\"\(NSRegularExpression.escapedPattern(for: prop))\"[^>]+content=\"([^\"]*)\""
                if let re = try? NSRegularExpression(pattern: pattern),
                   let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                   let r = Range(m.range(at: 1), in: html) { return decodeEntities(String(html[r])) }
            }
            return ""
        }
        let ogTitle = meta("og:title"), ogDesc = meta("og:description")
        if var p = IGProfilePage.parse(username: username, ogTitle: ogTitle, ogDesc: ogDesc,
                                       ogImage: meta("og:image"), desc: meta("description")) {
            // Visitante sem login não sabe nada sobre a SUA relação com o perfil.
            p.blockedYou = nil
            p.statusCheckedAt = nil
            p.checkedAt = nil
            p.unavailable = nil
            p.countsAt = Date()
            return .exists(p)
        }
        // Página genérica sem og: perfil não existe para visitantes.
        return ogTitle.isEmpty && ogDesc.isEmpty ? .missing : .unknown("og sem o @")
    }

    /// Garante que a verificação sem login funciona agora (cache de 15 min).
    @MainActor private static var controlOKAt: Date?
    @MainActor static func controlWorks() async -> Bool {
        if let t = controlOKAt, Date().timeIntervalSince(t) < 900 { return true }
        if case .exists = await fetch("instagram") { controlOKAt = Date(); return true }
        return false
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        let named = ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        if let re = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let ns = out as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let hex = ns.substring(with: m.range(at: 1)) == "x"
                let num = ns.substring(with: m.range(at: 2))
                if let v = UInt32(num, radix: hex ? 16 : 10), let sc = Unicode.Scalar(v) { result += String(Character(sc)) }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            out = result
        }
        for (k, v) in named { out = out.replacingOccurrences(of: k, with: v) }
        return out
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
