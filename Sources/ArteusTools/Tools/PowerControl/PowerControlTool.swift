import SwiftUI

/// Ferramenta: controle das configurações de energia do Mac (via `pmset`).
struct PowerControlTool: Tool {
    let id = "power-control"
    let title = "Controle de Energia"
    let summary = "Defina se o Mac dorme na bateria e no carregador, e ajustes avançados de energia."
    let systemImage = "bolt.fill"
    let tint = Color.orange
    let category = ToolCategory.system

    func makeView() -> AnyView {
        AnyView(PowerControlView())
    }
}
