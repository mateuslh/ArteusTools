import SwiftUI

/// Catálogo central de todas as ferramentas disponíveis no app.
///
/// É a única fonte da verdade sobre quais tools existem. Para adicionar uma
/// nova, inclua uma instância na lista de `makeDefault()`.
final class ToolRegistry: ObservableObject {
    @Published private(set) var tools: [any Tool]

    init(tools: [any Tool]) {
        self.tools = tools
    }

    /// Registro padrão do app. ⬇️ Adicione novas ferramentas aqui.
    static func makeDefault() -> ToolRegistry {
        #if os(macOS)
        ToolRegistry(tools: [
            PowerControlTool(),
            SystemInfoTool(),
            TokenUsageTool(),
            InstagramTrackerTool(),
        ])
        #else
        // No iOS só entram as ferramentas que funcionam fora do Mac
        // (pmset, barra de menus e leitura do ~/.claude são exclusivos do macOS).
        ToolRegistry(tools: [
            InstagramTrackerTool(),
            SystemInfoTool(),
        ])
        #endif
    }

    /// Busca uma ferramenta pelo identificador.
    func tool(id: String?) -> (any Tool)? {
        guard let id else { return nil }
        return tools.first { $0.id == id }
    }

    /// Categorias que realmente possuem ferramentas, na ordem de `ToolCategory`.
    var populatedCategories: [ToolCategory] {
        let present = Set(tools.map(\.category))
        return ToolCategory.allCases.filter { present.contains($0) }
    }

    /// Ferramentas de uma categoria.
    func tools(in category: ToolCategory) -> [any Tool] {
        tools.filter { $0.category == category }
    }

    /// Filtra por texto de busca (título ou descrição).
    func tools(matching query: String, in category: ToolCategory) -> [any Tool] {
        let base = tools(in: category)
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
            || $0.summary.localizedCaseInsensitiveContains(trimmed)
        }
    }
}
