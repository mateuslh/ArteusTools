import SwiftUI

/// Um módulo plugável do Arteus Tools.
///
/// Para criar uma nova ferramenta:
/// 1. Crie um tipo (struct) que conforme a `Tool`.
/// 2. Implemente `makeView()` devolvendo a sua interface.
/// 3. Registre uma instância em `ToolRegistry.makeDefault()`.
///
/// Veja `Tools/SystemInfo/SystemInfoTool.swift` como modelo mínimo.
protocol Tool: Identifiable {
    /// Identificador estável e único (usado na navegação e no estado).
    var id: String { get }

    /// Nome exibido na sidebar, na home e na barra de título.
    var title: String { get }

    /// Descrição curta de uma linha.
    var summary: String { get }

    /// Nome de um símbolo SF Symbols (ex.: "bolt.fill").
    var systemImage: String { get }

    /// Cor de destaque do ícone da ferramenta.
    var tint: Color { get }

    /// Categoria que agrupa a ferramenta na sidebar e na home.
    var category: ToolCategory { get }

    /// Constrói a interface da ferramenta.
    @MainActor func makeView() -> AnyView
}

extension Tool {
    var summary: String { "" }
}
