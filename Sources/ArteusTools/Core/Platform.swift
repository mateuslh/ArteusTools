import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Pequenas pontes entre macOS e iOS, para o mesmo código de interface
/// compilar nas duas plataformas.
enum Platform {
    static var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Abre uma URL no app padrão (navegador, Finder/Arquivos…).
    static func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    /// Copia um texto para a área de transferência.
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    /// Salva um texto em arquivo: no Mac, painel "Salvar"; no iOS, folha de compartilhamento.
    @MainActor
    static func saveText(_ text: String, suggestedName: String) {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suggestedName)
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
        share([url])
        #endif
    }

    #if os(iOS)
    /// Apresenta a folha de compartilhamento do iOS por cima da tela atual.
    @MainActor
    static func share(_ items: [Any]) {
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.first as? UIWindowScene,
              var top = scene.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: 60, width: 1, height: 1)
        top.present(vc, animated: true)
    }
    #endif
}

extension Color {
    /// Fundo de cartões/controles (equivalente ao `controlBackgroundColor` do Mac).
    static var platformControlBackground: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }

    /// Fundo da janela (equivalente ao `windowBackgroundColor` do Mac).
    static var platformWindowBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemGroupedBackground)
        #endif
    }
}

extension View {
    /// Subtítulo da barra de navegação (macOS 14+ e iOS 26+; ignorado antes disso).
    @ViewBuilder
    func platformSubtitle(_ text: String) -> some View {
        #if os(macOS)
        self.navigationSubtitle(text)
        #else
        if #available(iOS 26.0, *) {
            self.navigationSubtitle(text)
        } else {
            self
        }
        #endif
    }

    /// Tamanho fixo só no Mac (folhas/janelas); no iOS a folha ocupa a tela.
    @ViewBuilder
    func macFrame(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        #if os(macOS)
        self.frame(width: width, height: height)
        #else
        self
        #endif
    }

    /// Estilo de link no Mac; botão sem borda no iOS.
    @ViewBuilder
    func linkButtonStyle() -> some View {
        #if os(macOS)
        self.buttonStyle(.link)
        #else
        self.buttonStyle(.borderless)
        #endif
    }
}
