import SwiftUI
import AppKit

struct WidgetsSettingsView: View {
    @AppStorage("menubar.battery.enabled") private var batteryMenu = false
    @AppStorage("menubar.tokens.enabled") private var tokensMenu = false
    @AppStorage(SnapshotPublisher.exportKey) private var phoneExport = false

    @State private var publishStatus = ""

    var body: some View {
        Form {
            Section("Widgets na barra de menus") {
                Toggle(isOn: $batteryMenu) {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Energia")
                            Text("Bateria e comportamento de sono, com atalho \"nunca dormir\".")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "bolt.fill").foregroundStyle(.orange) }
                }
                Toggle(isOn: $tokensMenu) {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Uso de Tokens")
                            Text("Custo e tokens de todas as CLIs (Claude Code, Codex…).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "chart.bar.fill").foregroundStyle(Theme.accent) }
                }
                Text("Cada widget é independente — ligue só o que quiser. Aparecem como ícones na barra de menus do macOS.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("iPhone (via iCloud + Scriptable)") {
                Toggle("Espelhar o uso no iCloud Drive", isOn: $phoneExport)
                Text("Publica um resumo em iCloud Drive › Arteus Tools › usage.json. No iPhone, o app **Scriptable** lê esse arquivo e mostra um widget nativo na tela inicial.")
                    .font(.caption).foregroundStyle(.secondary)

                HStack {
                    Button("Publicar agora") { publishNow() }
                    Button("Copiar script do Scriptable") { copyScript() }
                    Button("Abrir pasta no iCloud") { revealFolder() }
                }
                if !publishStatus.isEmpty {
                    Text(publishStatus).font(.caption).foregroundStyle(.secondary)
                }

                DisclosureGroup("Passo a passo do iPhone") {
                    VStack(alignment: .leading, spacing: 6) {
                        step(1, "Ative \"Espelhar o uso no iCloud Drive\" acima e clique em \"Publicar agora\".")
                        step(2, "No iPhone, instale o app **Scriptable** (grátis na App Store).")
                        step(3, "No Scriptable › ajustes de bookmarks, crie um **File Bookmark** chamado `arteus-usage` apontando para iCloud Drive › Arteus Tools › usage.json.")
                        step(4, "Crie um script novo, cole o script copiado aqui e salve como \"Arteus\".")
                        step(5, "Na tela inicial, adicione um widget do Scriptable e escolha o script \"Arteus\".")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 4)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 520)
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(n).").bold()
            Text(text)
        }
    }

    private func publishNow() {
        publishStatus = "Publicando…"
        Task {
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                let report = TokenUsageService.generate()
                return SnapshotPublisher.publish(report: report)
            }.value
            publishStatus = ok
                ? "Publicado em \(SnapshotPublisher.jsonURL.path(percentEncoded: false))"
                : "Falha ao publicar (verifique se o iCloud Drive está ativo)."
        }
    }

    private func copyScript() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(SnapshotPublisher.scriptableScript, forType: .string)
        publishStatus = "Script copiado — cole no Scriptable no iPhone."
    }

    private func revealFolder() {
        let folder = SnapshotPublisher.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}
