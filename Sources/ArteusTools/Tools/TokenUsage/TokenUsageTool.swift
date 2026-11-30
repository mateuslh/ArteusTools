import SwiftUI

/// Ferramenta: uso de tokens de IA, unificado de todas as sessões do Claude Code.
struct TokenUsageTool: Tool {
    let id = "token-usage"
    let title = "Uso de Tokens"
    let summary = "Consumo de tokens e custo estimado, somando todas as sessões, por modelo, dia e projeto."
    let systemImage = "chart.bar.fill"
    let tint = Color.purple
    let category = ToolCategory.ai

    func makeView() -> AnyView {
        AnyView(TokenUsageView())
    }
}
