import Foundation
import SwiftUI
import WebKit

/// Download direto das listas usando a sessão do próprio usuário.
///
/// O login acontece na página oficial do Instagram dentro de um WKWebView
/// (o app nunca vê a senha; 2FA e "foi você?" funcionam). Depois, as listas são
/// lidas com `fetch` executado DENTRO da página do instagram.com já logada —
/// mesmos cookies, cabeçalhos, origem e fingerprint do site real — uma página
/// por vez, com pausas proativas entre requisições e backoff quando o Instagram
/// pede calma.
enum IGWeb {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    static let appID = "936619743392459" // App ID público do instagram.com (web)
    static var dataStore: WKWebsiteDataStore { .default() }

    static func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = userAgent
        return web
    }

    /// ID do usuário logado, se houver sessão salva.
    @MainActor
    static func loggedUserID() async -> String? {
        let cookies = await dataStore.httpCookieStore.allCookies()
            .filter { $0.domain.hasSuffix("instagram.com") }
        guard cookies.contains(where: { $0.name == "sessionid" && !$0.value.isEmpty }) else { return nil }
        return cookies.first { $0.name == "ds_user_id" }?.value
    }

    /// Apaga a sessão do Instagram guardada no app.
    @MainActor
    static func logout() async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: types)
        let ig = records.filter { $0.displayName.contains("instagram") || $0.displayName.contains("facebook") }
        await dataStore.removeData(ofTypes: types, for: ig)
    }
}

enum IGDirectError: LocalizedError {
    case notLoggedIn, sessionExpired, pageLoad
    case rateLimited(String)
    case http(Int, String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "Faça login no Instagram primeiro."
        case .sessionExpired: return "A sessão do Instagram expirou. Entre de novo."
        case .pageLoad: return "Não foi possível abrir o instagram.com."
        case .rateLimited(let m): return "O Instagram pediu para esperar várias vezes seguidas. Tente de novo mais tarde. Resposta: \(m)"
        case .http(let c, let m): return "O Instagram respondeu com erro \(c): \(m)"
        case .badResponse(let m): return "Resposta inesperada do Instagram: \(m)"
        }
    }
}

@MainActor
final class IGDirectDownloader: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var status = ""
    @Published var isRunning = false
    @Published var error: String?
    @Published private(set) var downloadedFollowers = 0
    @Published private(set) var downloadedFollowing = 0
    @Published private(set) var completedLists = 0
    @Published private(set) var startedAt: Date?

    /// WebView escondida que executa as requisições no contexto do instagram.com.
    let webView = IGWeb.makeWebView()

    private var task: Task<Void, Never>?
    private var loadContinuation: CheckedContinuation<Void, Error>?

    // Ritmo proativo (segundos, sempre aleatório).
    /// Intervalo mínimo entre QUALQUER duas requisições, aplicado em `get`.
    private var requestGap: ClosedRange<Double> = 5...10
    /// Pausa longa a cada `longPauseEvery` requisições.
    private var longPause: ClosedRange<Double> = 15...25
    private var longPauseEvery = 10
    /// Pausa entre a lista de seguidores e a de seguindo.
    private let listDelay = IGImportTiming.listDelay
    /// Tempo "lendo a página" depois de abrir o instagram.com, antes da 1ª requisição.
    private let warmup = IGImportTiming.warmup
    private var maxRetries = 3
    private var pageSize = 12

    private var lastRequestAt: Date?
    private var requestCount = 0
    /// Nome, foto, verificado etc. de cada conta (vem junto na listagem).
    private var profiles: [IGProfile] = []

    override init() {
        super.init()
        webView.navigationDelegate = self
    }

    func start(options: IGImportOptions = .init(), onDone: @escaping (IGSnapshot) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        IGProfileFetcher.shared.downloadActive = true // busca de perfis espera
        error = nil
        downloadedFollowers = 0
        downloadedFollowing = 0
        completedLists = 0
        startedAt = Date()
        requestGap = options.pace.requestGap
        longPause = options.pace.longPause
        longPauseEvery = max(1, options.longPauseEvery)
        maxRetries = min(3, max(0, options.maxRetries))
        pageSize = options.effectivePageSize
        task = Task {
            defer { isRunning = false; IGProfileFetcher.shared.downloadActive = false }
            do {
                let snap = try await run(options: options)
                try Task.checkCancellation()
                status = "Download concluído."
                onDone(options.applying(to: snap))
            } catch is CancellationError {
                status = "Cancelado."
            } catch {
                if Task.isCancelled {
                    status = "Cancelado."
                } else {
                    self.error = error.localizedDescription
                    status = ""
                    IGDirectDownloader.log(error.localizedDescription)
                }
            }
        }
    }

    func cancel() {
        task?.cancel()
        webView.evaluateJavaScript("window.__arteusImportAbort?.abort()", completionHandler: nil)
        loadContinuation?.resume(throwing: CancellationError())
        loadContinuation = nil
        webView.stopLoading()
    }

    func clearStatus() {
        guard !isRunning else { return }
        error = nil
        status = ""
    }

    private func run(options: IGImportOptions) async throws -> IGSnapshot {
        guard let uid = await IGWeb.loggedUserID() else { throw IGDirectError.notLoggedIn }
        lastRequestAt = nil
        requestCount = 0
        profiles = []

        status = "Abrindo o instagram.com…"
        try await loadInstagram()
        status = "Aguardando a página carregar…"
        try await sleep(warmup)

        var followers: [IGAccount] = []
        var following: [IGAccount] = []
        if options.scope.includesFollowers {
            followers = try await list("followers", uid, label: "Seguidores")
            completedLists += 1
        }
        if options.scope == .both {
            status = "Pausa entre as listas…"
            try await sleep(listDelay)
        }
        if options.scope.includesFollowing {
            following = try await list("following", uid, label: "Seguindo")
            completedLists += 1
        }

        IGProfileDirectory.shared.ingest(profiles)

        return IGSnapshot(
            id: UUID(), date: Date(), importedAt: Date(),
            sourceName: "API · \(options.scope.summary)",
            followers: followers.sorted { $0.username < $1.username },
            following: following.sorted { $0.username < $1.username },
            importedScope: options.scope
        )
    }

    private func list(_ kind: String, _ uid: String, label: String) async throws -> [IGAccount] {
        var out: [String: IGAccount] = [:]
        var maxID: String?
        var page = 0
        var cursors: Set<String> = []
        repeat {
            page += 1
            // Mesmos parâmetros que o site usa ao abrir a lista no perfil.
            var path = "/api/v1/friendships/\(uid)/\(kind)/?count=\(pageSize)"
            if kind == "followers" { path += "&search_surface=follow_list_page" }
            if let maxID, let enc = maxID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
                path += "&max_id=\(enc)"
            }
            status = "\(label): página \(page) (\(out.count) até agora)…"
            let json = try await get(path)
            try Task.checkCancellation()
            guard let users = json["users"] as? [[String: Any]] else {
                throw IGDirectError.badResponse(String(describing: json).prefix(200).description)
            }
            for u in users {
                guard let name = u["username"] as? String, !name.isEmpty else {
                    throw IGDirectError.badResponse("Uma conta veio sem nome de usuário. A listagem não foi salva.")
                }
                let profile = IGProfile.fromAPI(u, seen: Date())
                if let profile { profiles.append(profile) }
                out[name] = IGAccount(username: name, since: nil, pk: profile?.pk)
            }
            if kind == "followers" { downloadedFollowers = out.count }
            else { downloadedFollowing = out.count }
            if let next = json["next_max_id"] as? String, !next.isEmpty { maxID = next }
            else if let next = json["next_max_id"] as? NSNumber { maxID = next.stringValue }
            else { maxID = nil }
            if let maxID, !cursors.insert(maxID).inserted {
                throw IGDirectError.badResponse("A paginação repetiu uma página. Nenhuma listagem foi salva; tente novamente mais tarde.")
            }
        } while maxID != nil
        return Array(out.values)
    }

    // MARK: - Requisições dentro da página

    static let fetchJS = """
    const csrf = (document.cookie.match(/(?:^|; )csrftoken=([^;]+)/) || [])[1] || '';
    const claim = sessionStorage.getItem('www-claim-v2') || '0';
    const controller = new AbortController();
    window.__arteusImportAbort = controller;
    const timeout = setTimeout(() => controller.abort(), 60000);
    try {
    const r = await fetch(url, {
        credentials: 'include',
        signal: controller.signal,
        headers: {
            'Accept': '*/*',
            'X-IG-App-ID': appID,
            'X-CSRFToken': csrf,
            'X-IG-WWW-Claim': claim,
            'X-Requested-With': 'XMLHttpRequest'
        }
    });
    const claimHeader = r.headers.get('x-ig-set-www-claim');
    if (claimHeader) sessionStorage.setItem('www-claim-v2', claimHeader);
    return { status: r.status, body: await r.text(), url: r.url };
    } finally {
        clearTimeout(timeout);
        if (window.__arteusImportAbort === controller) delete window.__arteusImportAbort;
    }
    """

    /// GET com espaçamento proativo e backoff (60s, 120s, 240s + jitter) só quando
    /// o Instagram realmente pede calma (429 ou "please wait").
    private func get(_ path: String) async throws -> [String: Any] {
        var attempt = 0
        while true {
            try await throttle()
            let result = try await webView.callAsyncJavaScript(
                Self.fetchJS,
                arguments: ["url": "https://www.instagram.com\(path)", "appID": IGWeb.appID],
                contentWorld: .page
            ) as? [String: Any]

            let code = (result?["status"] as? NSNumber)?.intValue ?? 0
            let body = result?["body"] as? String ?? ""
            let finalURL = result?["url"] as? String ?? ""
            let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
            let message = (json?["message"] as? String) ?? String(body.prefix(160))
            let lower = message.lowercased()
            IGDirectDownloader.log("GET \(path) → \(code) \(String(body.prefix(300)))")

            if code == 200, let json, (json["status"] as? String) != "fail" { return json }

            if json?["require_login"] as? Bool == true || lower.contains("login_required")
                || finalURL.contains("/accounts/login") || (code == 200 && json == nil) {
                throw IGDirectError.sessionExpired
            }

            let isRateLimit = code == 429 || lower.contains("wait a few minutes") || lower.contains("please wait")
            guard isRateLimit else { throw IGDirectError.http(code, message) }

            attempt += 1
            if attempt > maxRetries { throw IGDirectError.rateLimited("\(code) \(message)") }
            let delay = 60 * pow(2, Double(attempt - 1)) + Double.random(in: 0...20)
            status = "O Instagram pediu calma (\(code)). Esperando \(Int(delay))s (tentativa \(attempt) de \(maxRetries))…"
            try await Task.sleep(for: .seconds(delay))
        }
    }

    /// Garante o espaçamento antes de toda requisição (inclusive novas tentativas).
    private func throttle() async throws {
        try Task.checkCancellation()
        if let last = lastRequestAt {
            var wait = Double.random(in: requestGap) - Date().timeIntervalSince(last)
            if requestCount % longPauseEvery == 0 {
                let long = Double.random(in: longPause)
                status += " pausa de \(Int(long))s"
                wait = max(wait, long)
            }
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
        }
        lastRequestAt = Date()
        requestCount += 1
    }

    private func sleep(_ range: ClosedRange<Double>) async throws {
        try await Task.sleep(for: .seconds(Double.random(in: range)))
    }

    // MARK: - Carregamento do instagram.com

    private func loadInstagram() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            loadContinuation = c
            webView.load(URLRequest(url: URL(string: "https://www.instagram.com/")!))
        }
        if webView.url?.path.contains("/accounts/login") == true { throw IGDirectError.sessionExpired }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            loadContinuation?.resume()
            loadContinuation = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            loadContinuation?.resume(throwing: IGDirectError.pageLoad)
            loadContinuation = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            loadContinuation?.resume(throwing: IGDirectError.pageLoad)
            loadContinuation = nil
        }
    }

    // MARK: - Log de diagnóstico

    static var logURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ArteusTools/InstagramTracker/download.log")
    }

    static func log(_ line: String) {
        let entry = "[\(Date().formatted(.iso8601))] \(line)\n"
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(Data(entry.utf8)); try? h.close()
        } else {
            try? entry.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - UI

#if os(macOS)
struct IGLoginWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { Self.make() }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

/// Hospeda a WebView do downloader na janela (invisível), para o JS rodar normalmente.
struct HiddenWebView: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#else
struct IGLoginWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { Self.make() }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Hospeda a WebView do downloader na tela (invisível), para o JS rodar normalmente.
struct HiddenWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#endif

extension IGLoginWebView {
    static func make() -> WKWebView {
        let web = IGWeb.makeWebView()
        web.load(URLRequest(url: URL(string: "https://www.instagram.com/accounts/login/")!))
        return web
    }
}

