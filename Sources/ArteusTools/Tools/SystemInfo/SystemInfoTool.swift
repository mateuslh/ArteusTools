import SwiftUI

/// Ferramenta de exemplo: informações somente-leitura do sistema.
/// Use este arquivo como modelo mínimo para criar novas tools.
struct SystemInfoTool: Tool {
    let id = "system-info"
    let title = "Informações do Sistema"
    let summary = Platform.isMac
        ? "Veja versão do macOS, chip, memória, tempo ligado e estado da bateria."
        : "Veja versão do iOS, modelo, memória, tempo ligado e estado da bateria."
    let systemImage = "cpu.fill"
    let tint = Color.blue
    let category = ToolCategory.system

    func makeView() -> AnyView {
        AnyView(SystemInfoView())
    }
}
