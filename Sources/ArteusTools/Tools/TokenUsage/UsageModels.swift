import Foundation

/// Registro normalizado de uso, emitido por cada provedor (Claude Code, Codex, …).
struct UsageRecord {
    var provider: String       // "Claude Code", "Codex"
    var model: String
    var day: String            // "YYYY-MM-DD"
    var timestamp: Date?       // instante completo (para janelas móveis)
    var project: String
    var input: Int             // input NÃO cacheado
    var output: Int            // inclui tokens de reasoning quando aplicável
    var cacheCreation: Int     // escrita de cache (Claude); 0 no OpenAI
    var cacheRead: Int         // leitura de cache / cached input
    var cost: Double
}

/// Totais agregados de um recorte.
struct UsageTotals: Equatable {
    var input = 0
    var output = 0
    var cacheCreation = 0
    var cacheRead = 0
    var messages = 0
    var cost: Double = 0

    var totalTokens: Int { input + output + cacheCreation + cacheRead }

    mutating func add(_ r: UsageRecord) {
        input += r.input
        output += r.output
        cacheCreation += r.cacheCreation
        cacheRead += r.cacheRead
        cost += r.cost
        messages += 1
    }
}

/// Recorte rotulado (por modelo / provedor / projeto).
struct UsageSlice: Identifiable {
    let label: String
    let totals: UsageTotals
    var id: String { label }
}

/// Ponto diário para os gráficos.
struct DayPoint: Identifiable {
    let date: Date
    let day: String
    let totals: UsageTotals
    var id: String { day }
}

/// Custo por dia e provedor (para o gráfico de barras empilhadas).
struct DailyProviderCost: Identifiable {
    let date: Date
    let provider: String
    let cost: Double
    var id: String { "\(date.timeIntervalSince1970)-\(provider)" }
}

/// Janela de limite/cota reportada por um provedor (ex.: Codex 5h / semanal).
struct RateWindow: Identifiable {
    let provider: String
    let label: String          // "5 horas", "Semana"
    let usedPercent: Double     // 0…100
    let resetsAt: Date?
    var id: String { provider + label }
    var remainingPercent: Double { max(0, 100 - usedPercent) }
}

/// Uso agregado dentro de uma janela de tempo móvel (5h, hoje, semana, mês).
struct WindowUsage: Identifiable {
    let label: String
    let totals: UsageTotals
    let byProvider: [UsageSlice]
    var id: String { label }
}

/// Relatório completo.
struct TokenUsageReport {
    var overall = UsageTotals()
    var byProvider: [UsageSlice] = []
    var byModel: [UsageSlice] = []
    var byProject: [UsageSlice] = []
    var byDay: [DayPoint] = []                 // crescente por data
    var dailyByProvider: [DailyProviderCost] = []
    var providers: [String] = []               // provedores presentes
    var windows: [WindowUsage] = []            // 5h, hoje, semana, mês
    var rateWindows: [RateWindow] = []         // cotas reais (Codex)
    var hasData: Bool { overall.messages > 0 }
}

/// Preços por modelo (US$ por 1 milhão de tokens) — Claude e OpenAI.
/// Cache: escrita 1,25× input (Claude); leitura/cached 0,1× input (ambos).
/// ⚠️ Preços do OpenAI são estimativas editáveis (podem variar por conta/modelo).
enum Pricing {
    static let table: [String: (input: Double, output: Double)] = [
        // Anthropic
        "claude-fable-5": (10, 50),
        "claude-mythos-5": (10, 50),
        "claude-opus-4-8": (5, 25),
        "claude-opus-4-7": (5, 25),
        "claude-opus-4-6": (5, 25),
        "claude-opus-4-5": (5, 25),
        "claude-opus-4-1": (15, 75),
        "claude-opus-4-0": (15, 75),
        "claude-sonnet-5": (3, 15),
        "claude-sonnet-4-6": (3, 15),
        "claude-sonnet-4-5": (3, 15),
        "claude-sonnet-4-0": (3, 15),
        "claude-haiku-4-5": (1, 5),
        // OpenAI (estimativas)
        "gpt-5.5": (1.25, 10),
        "gpt-5": (1.25, 10),
        "gpt-5-codex": (1.25, 10),
        "gpt-5-mini": (0.25, 2),
        "gpt-5-nano": (0.05, 0.40),
        "gpt-4.1": (2, 8),
        "gpt-4.1-mini": (0.40, 1.60),
        "gpt-4o": (2.5, 10),
        "o3": (2, 8),
        "o4-mini": (1.1, 4.4),
    ]

    static func rate(for model: String) -> (input: Double, output: Double)? {
        if let exact = table[model] { return exact }
        let m = model.lowercased()
        if m.contains("opus") { return (5, 25) }
        if m.contains("sonnet") { return (3, 15) }
        if m.contains("haiku") { return (1, 5) }
        if m.contains("gpt-5") { return (1.25, 10) }
        if m.contains("gpt-4") { return (2.5, 10) }
        if m.hasPrefix("o3") || m.hasPrefix("o4") { return (2, 8) }
        if m.contains("gpt") { return (2.5, 10) }
        return nil
    }

    /// Custo estimado. `cacheCreation` só existe no Claude (write 1,25×);
    /// `cacheRead`/cached custa 0,1× do input nos dois.
    static func cost(model: String, input: Int, output: Int,
                     cacheCreation: Int, cacheRead: Int) -> Double {
        guard let r = rate(for: model) else { return 0 }
        let dollars =
            Double(input) * r.input +
            Double(output) * r.output +
            Double(cacheCreation) * r.input * 1.25 +
            Double(cacheRead) * r.input * 0.10
        return dollars / 1_000_000
    }
}
