import Foundation

/// Coleta uso de tokens de todos os provedores e monta o relatório agregado.
enum TokenUsageService {
    /// O painel e o menu podem pedir atualização juntos. Duas varreduras pesadas
    /// concorrentes disputavam CPU/memória e faziam ambas parecerem travadas.
    private static let generationLock = NSLock()

    /// ⬇️ Provedores suportados. Adicione novos aqui (ex.: Gemini, Cursor).
    static let providers: [UsageProvider] = [
        ClaudeCodeProvider(),
        CodexProvider(),
    ]

    static func generate() -> TokenUsageReport {
        let started = ContinuousClock.now
        if !generationLock.try() {
            TokenUsageDiagnostics.log("generate waiting reason=another-scan-in-progress")
            generationLock.lock()
        }
        defer { generationLock.unlock() }
        TokenUsageDiagnostics.log("generate start lockWait=\(TokenUsageDiagnostics.elapsed(since: started))")
        var records: [UsageRecord] = []
        for provider in providers {
            let providerStarted = ContinuousClock.now
            TokenUsageDiagnostics.log("collect begin provider=\(provider.name)")
            records += provider.collect()
            TokenUsageDiagnostics.log("collect done provider=\(provider.name) totalRecords=\(records.count) elapsed=\(TokenUsageDiagnostics.elapsed(since: providerStarted))")
        }
        TokenUsageDiagnostics.log("aggregate begin records=\(records.count)")
        var report = aggregate(records)
        TokenUsageDiagnostics.log("windows begin")
        report.windows = computeWindows(records)
        TokenUsageDiagnostics.log("rate-windows begin")
        report.rateWindows = providers.flatMap { $0.rateWindows() }
        TokenUsageDiagnostics.log("generate done records=\(records.count) elapsed=\(TokenUsageDiagnostics.elapsed(since: started))")
        return report
    }

    private static func computeWindows(_ records: [UsageRecord]) -> [WindowUsage] {
        let now = Date()
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        let startOfMonth = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? startOfToday
        let defs: [(String, Date)] = [
            ("Últimas 5h", now.addingTimeInterval(-5 * 3600)),
            ("Hoje", startOfToday),
            ("7 dias", now.addingTimeInterval(-7 * 86400)),
            ("Este mês", startOfMonth),
        ]
        return defs.map { label, since in
            var totals = UsageTotals()
            var byProv: [String: UsageTotals] = [:]
            for r in records where (r.timestamp ?? .distantPast) >= since {
                totals.add(r)
                byProv[r.provider, default: UsageTotals()].add(r)
            }
            let slices = byProv.map { UsageSlice(label: $0.key, totals: $0.value) }
                .sorted { $0.totals.cost > $1.totals.cost }
            return WindowUsage(label: label, totals: totals, byProvider: slices)
        }
    }

    // MARK: - Agregação

    private static func aggregate(_ records: [UsageRecord]) -> TokenUsageReport {
        var report = TokenUsageReport()
        guard !records.isEmpty else { return report }

        var byProvider: [String: UsageTotals] = [:]
        var byModel: [String: UsageTotals] = [:]
        var byProject: [String: UsageTotals] = [:]
        var byDay: [String: UsageTotals] = [:]
        var dailyProvider: [String: Double] = [:]   // chave "dia|provedor"

        for r in records {
            report.overall.add(r)
            byProvider[r.provider, default: UsageTotals()].add(r)
            byModel[r.model, default: UsageTotals()].add(r)
            byProject[r.project, default: UsageTotals()].add(r)
            if !r.day.isEmpty {
                byDay[r.day, default: UsageTotals()].add(r)
                dailyProvider["\(r.day)|\(r.provider)", default: 0] += r.cost
            }
        }

        report.byProvider = byProvider.map { UsageSlice(label: $0.key, totals: $0.value) }
            .sorted { $0.totals.cost > $1.totals.cost }
        report.byModel = byModel.map { UsageSlice(label: $0.key, totals: $0.value) }
            .sorted { $0.totals.cost > $1.totals.cost }
        report.byProject = byProject.map { UsageSlice(label: $0.key, totals: $0.value) }
            .sorted { $0.totals.cost > $1.totals.cost }
        report.providers = report.byProvider.map(\.label)

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.timeZone = TimeZone(identifier: "UTC")

        report.byDay = byDay.compactMap { key, totals in
            guard let date = fmt.date(from: key) else { return nil }
            return DayPoint(date: date, day: key, totals: totals)
        }
        .sorted { $0.date < $1.date }

        report.dailyByProvider = dailyProvider.compactMap { key, cost in
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, let date = fmt.date(from: parts[0]) else { return nil }
            return DailyProviderCost(date: date, provider: parts[1], cost: cost)
        }
        .sorted { $0.date < $1.date }

        return report
    }
}
