import SwiftUI

@MainActor
final class BatteryMenuViewModel: ObservableObject {
    @Published var batteryLevel = "—"
    @Published var batteryState = "—"
    @Published var summaryBattery = "…"
    @Published var summaryAC = "…"
    @Published var neverSleeps = false
    @Published var busy = false
    @Published var status = ""

    func load() {
        Task {
            let sys = await Task.detached(priority: .userInitiated) { SystemInfoService.snapshot() }.value
            let current = await Task.detached(priority: .userInitiated) { try? PMSetManager.readCurrent() }.value
            batteryLevel = sys.batteryLevel
            batteryState = sys.batteryState
            if let c = current {
                summaryBattery = c.battery.summary
                summaryAC = c.ac.summary
                neverSleeps = (c.battery.sleep == 0 && c.ac.sleep == 0)
            }
        }
    }

    func applyNeverSleep() {
        busy = true
        status = "Aguardando autenticação…"
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try PMSetManager.apply(battery: .neverSleep, ac: .neverSleep)
                }.value
                status = "Configurado para nunca dormir."
            } catch let e as PMSetManager.PMError {
                status = e.localizedDescription
            } catch {
                status = error.localizedDescription
            }
            busy = false
            load()
        }
    }
}

/// Conteúdo do menu da barra: energia.
struct BatteryMenuWidget: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.openWindow) private var openWindow
    @StateObject private var vm = BatteryMenuViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ToolIcon(systemImage: "bolt.fill", tint: .orange, size: 22)
                Text("Energia").font(.headline)
                Spacer()
            }

            HStack {
                Label(vm.batteryLevel, systemImage: "battery.100")
                Spacer()
                Text(vm.batteryState).foregroundStyle(.secondary)
            }
            .font(.subheadline)

            Divider()

            row("Bateria", vm.summaryBattery)
            row("Carregador", vm.summaryAC)

            if !vm.status.isEmpty {
                Text(vm.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }

            HStack(spacing: 8) {
                Button {
                    vm.applyNeverSleep()
                } label: {
                    HStack(spacing: 5) {
                        if vm.busy { ProgressView().controlSize(.small) }
                        Text("Nunca dormir")
                    }
                }
                .disabled(vm.busy || vm.neverSleeps)

                Button("Abrir") {
                    app.selection = "power-control"
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button {
                    vm.load()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { vm.load() }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.subheadline).bold()
        }
    }
}
