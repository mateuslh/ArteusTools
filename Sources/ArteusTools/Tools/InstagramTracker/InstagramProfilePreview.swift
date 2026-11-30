import SwiftUI
import WebKit

/// Estado do preview do perfil (carregando, URL atual, voltar).
@MainActor
final class IGProfilePreviewModel: NSObject, ObservableObject, WKNavigationDelegate {
    let username: String
    let webView: WKWebView
    @Published var isLoading = true
    @Published var progress: Double = 0
    @Published var canGoBack = false
    @Published var failed: String?
    private var observations: [NSKeyValueObservation] = []

    var profileURL: URL { URL(string: "https://www.instagram.com/\(username)/")! }

    init(username: String) {
        self.username = username
        // Mesmo data store do login: se o usuário já entrou no Instagram pelo app,
        // o preview mostra o perfil completo (posts, privados que você segue etc.).
        self.webView = IGWeb.makeWebView()
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        observations = [
            webView.observe(\.estimatedProgress) { [weak self] w, _ in
                let p = w.estimatedProgress
                Task { @MainActor in self?.progress = p }
            },
            webView.observe(\.isLoading) { [weak self] w, _ in
                let l = w.isLoading
                Task { @MainActor in self?.isLoading = l }
            },
            webView.observe(\.canGoBack) { [weak self] w, _ in
                let b = w.canGoBack
                Task { @MainActor in self?.canGoBack = b }
            },
        ]
        load()
    }

    func load() {
        failed = nil
        webView.load(URLRequest(url: profileURL))
    }

    func reload() {
        if webView.url == nil { load() } else { webView.reload() }
    }

    func goBack() { webView.goBack() }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.handle(error) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.handle(error) }
    }

    private func handle(_ error: Error) {
        let ns = error as NSError
        guard ns.code != NSURLErrorCancelled else { return }
        failed = error.localizedDescription
    }
}

private struct IGWebHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

/// Preview do perfil real do Instagram (o site), embutido na ficha da pessoa.
struct IGProfilePreview: View {
    @StateObject private var model: IGProfilePreviewModel

    init(username: String) {
        _model = StateObject(wrappedValue: IGProfilePreviewModel(username: username))
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            ZStack(alignment: .top) {
                IGWebHost(webView: model.webView)
                if model.isLoading && model.progress < 1 {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                        .tint(IGStyle.magenta)
                        .frame(height: 2)
                }
                if let failed = model.failed {
                    VStack(spacing: 10) {
                        Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Não deu para carregar o perfil").font(.headline)
                        Text(failed).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Tentar de novo") { model.load() }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.platformWindowBackground)
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!model.canGoBack)
                .help("Voltar")
            Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }
                .help("Recarregar")
            Label("instagram.com/\(model.username)", systemImage: "lock.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity)
            Button { igOpenProfile(model.username) } label: { Image(systemName: "arrow.up.right.square") }
                .help("Abrir no navegador")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
