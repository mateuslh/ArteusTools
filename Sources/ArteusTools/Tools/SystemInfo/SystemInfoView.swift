import SwiftUI

struct SystemInfoView: View {
    @State private var snapshot = SystemSnapshot()

    var body: some View {
        Form {
            Section("Sistema") {
                LabeledContent("Sistema operacional", value: snapshot.osVersion)
                LabeledContent(Platform.isMac ? "Nome do computador" : "Nome do aparelho", value: snapshot.hostName)
                LabeledContent("Tempo ligado", value: snapshot.uptime)
            }
            Section("Hardware") {
                LabeledContent("Modelo", value: snapshot.model)
                LabeledContent("Processador", value: snapshot.chip)
                LabeledContent("CPU", value: snapshot.cores)
                LabeledContent("Memória", value: snapshot.memory)
            }
            Section("Bateria") {
                LabeledContent("Carga", value: snapshot.batteryLevel)
                LabeledContent("Estado", value: snapshot.batteryState)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Informações do Sistema")
        .platformSubtitle(Platform.isMac ? "Visão geral do seu Mac" : "Visão geral do seu iPhone")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    reload()
                } label: {
                    Label("Atualizar", systemImage: "arrow.clockwise")
                }
                .help("Atualizar as informações")
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        snapshot = SystemInfoService.snapshot()
    }
}
