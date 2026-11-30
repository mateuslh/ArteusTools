import Foundation

/// Categorias usadas para agrupar as ferramentas na sidebar e na home.
///
/// Para adicionar uma nova categoria, basta incluir um caso aqui — a ordem de
/// declaração define a ordem de exibição.
enum ToolCategory: String, CaseIterable, Identifiable, Hashable {
    case system = "Sistema"
    case ai = "IA"
    case network = "Rede"
    case media = "Mídia"
    case developer = "Desenvolvimento"
    case utilities = "Utilitários"

    var id: String { rawValue }

    /// Título exibido no cabeçalho da seção.
    var label: String { rawValue }
}
