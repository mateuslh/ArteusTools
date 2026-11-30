import AppKit
import WebKit
import SwiftUI

/// Prévia rápida de um perfil, estilo Quick Look:
/// passe o mouse em alguém e aperte Espaço — ou dê um Force Touch no trackpad.
@MainActor
final class IGPeek: ObservableObject {
    static let shared = IGPeek()

    /// Quem está sob o mouse agora (linhas, chips, avatares registram isso).
    var hovered: String?
    @Published var shown: String?
    /// Foto de perfil em tela grande (Force Touch na foto).
    @Published var photo: String?

    private var monitor: Any?

    func show(_ username: String) {
        withAnimation(.spring(duration: 0.3)) { shown = username }
    }

    func showPhoto(_ username: String) {
        withAnimation(.spring(duration: 0.32, bounce: 0.25)) { photo = username }
    }

    func closeAll() {
        withAnimation(.snappy(duration: 0.2)) { shown = nil; photo = nil }
    }

    func hover(_ username: String, _ inside: Bool) {
        if inside { hovered = username } else if hovered == username { hovered = nil }
    }

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .pressure]) { [weak self] e in
            guard let self else { return e }
            switch e.type {
            case .pressure:
                IGForce.shared.pressure(e)
                return e
            case .keyDown:
                if e.keyCode == 53, self.shown != nil || self.photo != nil { // Esc
                    self.closeAll()
                    return nil
                }
                guard e.keyCode == 49, e.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty else { return e }
                // Não rouba o Espaço de campos de texto.
                if NSApp.keyWindow?.firstResponder is NSTextView { return e }
                if self.shown != nil || self.photo != nil {
                    self.closeAll()
                    return nil
                }
                guard let u = self.hovered else { return e }
                withAnimation(.spring(duration: 0.3)) { self.shown = u }
                return nil
            default:
                return e
            }
        }
    }

    func uninstall() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        shown = nil
    }
}

// MARK: - Force Touch em tudo

/// Central do Force Touch: o elemento sob o mouse registra o que fazer num clique forte.
/// Elementos aninhados (avatar dentro de uma linha) — vale o mais interno.
@MainActor
final class IGForce {
    static let shared = IGForce()
    private var stack: [(id: UUID, action: () -> Void)] = []
    private var fired = false
    private var suppressUntil = Date.distantPast

    func enter(_ id: UUID, _ action: @escaping () -> Void) {
        stack.removeAll { $0.id == id }
        stack.append((id, action))
    }

    func exit(_ id: UUID) { stack.removeAll { $0.id == id } }

    func pressure(_ e: NSEvent) {
        if e.stage >= 2, !fired, let top = stack.last {
            fired = true
            // O Force Touch vem com um clique normal ao soltar: esse clique é descartado.
            suppressUntil = Date().addingTimeInterval(1.2)
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            top.action()
        } else if e.stage == 0 {
            fired = false
        }
    }

    /// Botões chamam antes de agir: true = este clique foi o fim de um Force Touch, ignore.
    func consumeTap() -> Bool {
        guard Date() < suppressUntil else { return false }
        suppressUntil = .distantPast
        return true
    }
}

private struct IGForceTouch: ViewModifier {
    let action: () -> Void
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside { IGForce.shared.enter(id, action) } else { IGForce.shared.exit(id) }
            }
            .onDisappear { IGForce.shared.exit(id) }
    }
}

extension View {
    /// Ação no clique forte (Force Touch) sobre este elemento.
    func igForce(_ action: @escaping () -> Void) -> some View {
        modifier(IGForceTouch(action: action))
    }

    /// Pessoa sob o mouse: Espaço ou Force Touch abrem a prévia do perfil.
    func igPeekable(_ username: String) -> some View {
        onHover { IGPeek.shared.hover(username, $0) }
            .igForce { IGPeek.shared.show(username) }
    }
}

/// Espiar uma lista (aba ou card) sem sair de onde está.
struct IGListPeek: View {
    let title: String
    let icon: String
    let color: Color
    let usernames: [String]
    let onSelect: (String) -> Void
    var onSeeAll: (() -> Void)? = nil
    private let limit = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title).font(.headline)
                Spacer()
                Text(usernames.count.formatted()).font(.headline).monospacedDigit().foregroundStyle(color)
            }
            if usernames.isEmpty {
                Text("Ninguém por aqui.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
            } else {
                VStack(spacing: 1) {
                    ForEach(usernames.prefix(limit), id: \.self) { u in
                        IGMiniRow(username: u, detail: IGProfileDirectory.shared.profile(u)?.followerCount.map { "\(IGNum.compact($0)) seg." },
                                  onSelect: onSelect)
                    }
                }
                if usernames.count > limit || onSeeAll != nil {
                    Button { onSeeAll?() } label: {
                        Label(usernames.count > limit ? "Ver todos (\(usernames.count))" : "Abrir lista", systemImage: "arrow.right")
                    }
                    .buttonStyle(.link).font(.callout)
                }
            }
            Text("Force Touch numa pessoa para espiar o perfil").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 300)
    }
}

/// Cartão flutuante com o site do perfil e ações rápidas.
struct IGPeekOverlay: View {
    @ObservedObject private var peek = IGPeek.shared
    let insights: IGInsights
    let onOpenSheet: (String) -> Void

    var body: some View {
        if let u = peek.shown {
            ZStack {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .onTapGesture { if !IGForce.shared.consumeTap() { close() } }
                card(u)
                    .transition(.scale(scale: 0.88).combined(with: .opacity))
            }
        }
    }

    private func close() { withAnimation(.snappy(duration: 0.2)) { peek.shown = nil } }

    private func card(_ u: String) -> some View {
        let person = insights.person(u)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                IGAvatar(username: u, size: 34, hoverCard: false)
                IGNameLabel(username: u, font: .headline)
                Spacer()
                IGFollowButton(username: u, youFollow: person.youFollow, since: insights.latest?.date)
                    .opacity(person.youFollow || person.followsYou ? 1 : 0)
                Button { close() } label: { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }
            .padding(12)
            .background(.bar)
            IGProfilePreview(username: u).id(u)
            HStack {
                Text("Espaço ou Esc para fechar").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button { close(); onOpenSheet(u) } label: { Label("Abrir ficha", systemImage: "person.text.rectangle") }
                Button { igOpenProfile(u) } label: { Label("Navegador", systemImage: "safari") }
            }
            .controlSize(.small)
            .padding(10)
            .background(.bar)
        }
        .frame(width: 440, height: 640)
        .background(Color.platformWindowBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
    }
}

// MARK: - Foto de perfil em tela grande

/// Mostra na hora a foto salva (150 px) e troca pela versão em alta quando chegar.
@MainActor
final class IGHDPhotos {
    static let shared = IGHDPhotos()
    private let cache = NSCache<NSString, NSImage>()
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpAdditionalHeaders = ["User-Agent": IGWeb.userAgent]
        return URLSession(configuration: c)
    }()

    func image(_ username: String) async -> NSImage? {
        if let c = cache.object(forKey: username as NSString) { return c }
        guard let url = await IGPhotoProbe.shared.hdURL(username),
              let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let img = NSImage(data: data) else { return nil }
        cache.setObject(img, forKey: username as NSString)
        return img
    }
}

struct IGPhotoViewer: View {
    @ObservedObject private var peek = IGPeek.shared

    var body: some View {
        if let u = peek.photo {
            ZStack {
                Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                    .overlay(Color.black.opacity(0.35).ignoresSafeArea())
                    .onTapGesture { if !IGForce.shared.consumeTap() { peek.closeAll() } }
                IGPhotoCard(username: u)
                    .id(u)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
    }
}

private struct IGPhotoCard: View {
    let username: String
    @State private var hd: NSImage?
    @State private var loading = true
    @State private var base: NSImage?
    @ObservedObject private var dir = IGProfileDirectory.shared

    var body: some View {
        let side: CGFloat = 440
        VStack(spacing: 14) {
            ZStack {
                if let img = hd ?? base {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .blur(radius: hd == nil ? 3 : 0)
                } else {
                    IGAvatar(username: username, size: side, hoverCard: false)
                }
                if loading && hd == nil {
                    ProgressView().controlSize(.large)
                        .padding(14).background(.ultraThinMaterial, in: Circle())
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.15)))
            .shadow(color: .black.opacity(0.45), radius: 40, y: 18)
            .animation(.easeOut(duration: 0.25), value: hd != nil)

            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    Text("@\(username)").font(.title3.bold())
                    IGAccountMarks(profile: dir.profile(username), size: 14, tips: false)
                }
                if let n = dir.name(username) { Text(n).font(.callout).foregroundStyle(.secondary) }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 6)

            HStack(spacing: 10) {
                Button { IGPeek.shared.closeAll(); IGPeek.shared.show(username) } label: { Label("Espiar perfil", systemImage: "eye") }
                Button { igOpenProfile(username) } label: { Label("Navegador", systemImage: "safari") }
                if let img = hd ?? base {
                    Button { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([img]) } label: {
                        Label("Copiar foto", systemImage: "doc.on.doc")
                    }
                }
            }
            .controlSize(.large)
            Text(hd == nil && !loading ? "Foto em alta indisponível · mostrando a salva" : "Esc, Espaço ou clique fora para fechar")
                .font(.caption).foregroundStyle(.white.opacity(0.7))
        }
        .task {
            base = dir.cachedImage(username)
            if base == nil { base = await dir.loadImage(username) }
            hd = await IGHDPhotos.shared.image(username)
            loading = false
        }
    }
}

// MARK: - Sonda: abre o perfil de verdade para achar a foto em alta

/// A foto em alta da pessoa não vem no HTML inicial (lá só está a SUA, do menu): o site
/// a carrega depois. A sonda abre o perfil numa WebView invisível, escuta as respostas
/// que o próprio site recebe (procurando `hd_profile_pic_url_info` perto do @ certo) e,
/// em último caso, usa a imagem do cabeçalho cujo texto alternativo cita o @ da pessoa.
@MainActor
final class IGPhotoProbe {
    static let shared = IGPhotoProbe()

    let webView: WKWebView
    private let nav: IGNavWaiter
    private var busy = false

    private static let captureJS = """
    (function () {
      if (window.__arteusPicsHooked) return;
      window.__arteusPicsHooked = true;
      window.__arteusPics = [];
      const scan = (t) => {
        if (typeof t !== 'string' || t.indexOf('hd_profile_pic_url_info') < 0) return;
        const re = /"hd_profile_pic_url_info":\\{"url":"([^"]+)"/g;
        let m;
        while ((m = re.exec(t)) !== null) {
          const near = t.slice(Math.max(0, m.index - 4000), m.index + 4000);
          const users = (near.match(/"username":"([^"]+)"/g) || []).map(x => x.slice(12, -1));
          window.__arteusPics.push({ url: m[1], users: users });
        }
      };
      const of = window.fetch;
      window.fetch = async function (...a) {
        const r = await of.apply(this, a);
        try { r.clone().text().then(scan).catch(() => {}); } catch (e) {}
        return r;
      };
      const os = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.send = function (...a) {
        this.addEventListener('load', () => { try { scan(this.responseText); } catch (e) {} });
        return os.apply(this, a);
      };
      document.addEventListener('DOMContentLoaded', () => {
        document.querySelectorAll('script[type="application/json"]').forEach(s => scan(s.textContent));
      });
    })();
    """

    private init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = IGWeb.dataStore
        config.userContentController.addUserScript(
            WKUserScript(source: Self.captureJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1100, height: 850), configuration: config)
        webView.customUserAgent = IGWeb.userAgent
        nav = IGNavWaiter(webView)
    }

    func hdURL(_ username: String) async -> URL? {
        guard !busy, let enc = username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://www.instagram.com/\(enc)/") else { return nil }
        busy = true
        defer { busy = false }
        do { try await nav.load(url) } catch { return nil }

        let pickJS = """
        const target = user.toLowerCase();
        const caps = (window.__arteusPics || []);
        // 1) Resposta do site com o @ certo por perto (o mais perto possível).
        const hit = caps.find(c => c.users.length && c.users[0].toLowerCase() === target)
                 || caps.find(c => c.users.some(u => u.toLowerCase() === target));
        if (hit) return 'cap|' + hit.url;
        // 2) Imagem do cabeçalho com o @ da pessoa no texto alternativo (nunca a do menu).
        const img = [...document.querySelectorAll('img')].find(i => {
          const alt = (i.alt || '').toLowerCase();
          return alt.includes(target) && (alt.includes('profile') || alt.includes('perfil'));
        });
        if (img && img.src) return 'img|' + (img.currentSrc || img.src);
        return 'wait';
        """
        let end = Date().addingTimeInterval(12)
        var found: String?
        while Date() < end {
            if let r = try? await webView.callAsyncJavaScript(pickJS, arguments: ["user": username], contentWorld: .page) as? String,
               r != "wait" {
                found = r
                // Uma imagem do cabeçalho é boa, mas a resposta do site costuma chegar logo e é maior.
                if r.hasPrefix("cap|") { break }
                try? await Task.sleep(for: .milliseconds(1500))
                if let r2 = try? await webView.callAsyncJavaScript(pickJS, arguments: ["user": username], contentWorld: .page) as? String,
                   r2.hasPrefix("cap|") { found = r2 }
                break
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
        guard let f = found, let bar = f.firstIndex(of: "|") else {
            IGDirectDownloader.log("FOTO HD @\(username) → não achei na página")
            return nil
        }
        let how = f[..<bar]
        let raw = String(f[f.index(after: bar)...])
            .replacingOccurrences(of: "\\u0026", with: "&").replacingOccurrences(of: "\\/", with: "/")
        IGDirectDownloader.log("FOTO HD @\(username) → ok (\(how == "cap" ? "resposta do site" : "imagem do cabeçalho"))")
        return URL(string: raw)
    }
}
