#if os(macOS)
import SwiftUI
import AppKit

@main
struct ArteusToolsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var registry = ToolRegistry.makeDefault()
    @StateObject private var appState = AppState()
    @StateObject private var tokenUsage = TokensMenuViewModel()

    @AppStorage("menubar.battery.enabled") private var batteryMenu = true
    @AppStorage("menubar.tokens.enabled") private var tokensMenu = true

    var body: some Scene {
        // Janela principal (única, reabrível pela Dock ou pelos widgets).
        Window("Arteus Tools", id: "main") {
            RootView()
                .environmentObject(registry)
                .environmentObject(appState)
                .frame(minWidth: 720, minHeight: 560)
        }
        .windowToolbarStyle(.unified)
        .commands { SidebarCommands() }

        // Widget da barra de menus: Energia (independente).
        MenuBarExtra("Energia — Arteus", systemImage: "bolt.fill", isInserted: stable($batteryMenu)) {
            BatteryMenuWidget().environmentObject(appState)
        }
        .menuBarExtraStyle(.window)

        // Widget da barra de menus: Uso de Tokens (independente).
        MenuBarExtra(isInserted: stable($tokensMenu)) {
            TokensMenuWidget(vm: tokenUsage).environmentObject(appState)
        } label: {
            TokensMenuBarLabel(report: tokenUsage.report, loading: tokenUsage.loading)
                .task { tokenUsage.loadIfNeeded() }
        }
        .menuBarExtraStyle(.window)

        // Preferências (⌘,) — gerenciar widgets e o espelhamento no iPhone.
        Settings {
            WidgetsSettingsView()
        }
    }

    /// Binding que só propaga quando o valor muda de fato.
    /// Evita o loop infinito do `MenuBarExtra(isInserted:)` com `@AppStorage`
    /// (o SwiftUI reescreve o binding via KVO e realimenta a atualização).
    private func stable(_ source: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { source.wrappedValue },
            set: { newValue in
                if newValue != source.wrappedValue { source.wrappedValue = newValue }
            }
        )
    }
}

/// App normal no Dock; mantém-se vivo se houver widgets na barra de menus.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Se o espelhamento para o iPhone estiver ligado, publica ao iniciar.
        if SnapshotPublisher.isEnabled {
            Task.detached(priority: .utility) {
                let report = TokenUsageService.generate()
                SnapshotPublisher.publishIfEnabled(report: report)
            }
        }
    }

    /// Só encerra ao fechar a janela se NENHUM widget da barra de menus estiver ativo.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        let d = UserDefaults.standard
        let anyMenu = d.bool(forKey: "menubar.battery.enabled") || d.bool(forKey: "menubar.tokens.enabled")
        return !anyMenu
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        true
    }
}
#endif
