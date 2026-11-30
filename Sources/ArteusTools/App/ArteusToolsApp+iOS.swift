#if os(iOS)
import SwiftUI

/// Ponto de entrada do Arteus Tools no iPhone/iPad.
/// (No Mac o ponto de entrada é `ArteusToolsApp`, com janela e barra de menus.)
@main
struct ArteusToolsMobileApp: App {
    @StateObject private var registry = ToolRegistry.makeDefault()
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(registry)
                .environmentObject(appState)
                .tint(Theme.accent)
        }
    }
}
#endif
