import SwiftUI

/// Estado de navegação global do app.
final class AppState: ObservableObject {
    /// Identificador especial da tela inicial (hub).
    static let homeID = "__home__"

    /// Item selecionado na sidebar. `homeID` representa a home.
    #if os(macOS)
    @Published var selection: String? = "token-usage"
    #else
    @Published var selection: String? = nil   // iPhone: começa na lista
    #endif

    /// Texto de busca da sidebar.
    @Published var search: String = ""

    func openHome() { selection = AppState.homeID }
    func open(_ tool: any Tool) { selection = tool.id }

    var isHome: Bool { selection == AppState.homeID }
}
