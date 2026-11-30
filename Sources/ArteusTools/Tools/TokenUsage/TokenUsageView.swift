import SwiftUI
import Charts

@MainActor
final class TokenUsageViewModel: ObservableObject {
    @Published var report = TokenUsageReport()
    @Published var isLoading = false
    @Published var loaded = false

    func load() {
        isLoading = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                TokenUsageService.generate()
            }.value
            report = result
            isLoading = false
            loaded = true
        }
    }
}

// MARK: - Cores

func providerColor(_ p: String) -> Color {
    switch p {
    case "Claude Code": return .orange
    case "Codex": return .teal
    default: return Theme.accent
    }
}

func modelColor(_ model: String) -> Color {
    let l = model.lowercased()
    if l.contains("claude") { return .orange }
    if l.contains("gpt") || l.hasPrefix("o3") || l.hasPrefix("o4") { return .teal }
    return Theme.accent
}

/// Verde (folga) → laranja → vermelho, conforme o quanto já foi usado.
func usageColor(_ usedPercent: Double) -> Color {
    usedPercent >= 90 ? .red : usedPercent >= 70 ? .orange : .green
}

/// Barra de cota (quanto já usei / quanto resta / quando reseta).
struct QuotaBar: View {
    let window: RateWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(window.provider) · \(window.label)").font(.subheadline).bold()
                Spacer()
                Text("\(Format.pct(window.remainingPercent)) livre")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(usageColor(window.usedPercent))
            }
            ProgressView(value: min(1, window.usedPercent / 100))
                .tint(usageColor(window.usedPercent))
            HStack {
                Text("\(Format.pct(window.usedPercent)) usado").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if window.resetsAt != nil {
                    Text(Format.untilReset(window.resetsAt)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Cartão compacto de uso numa janela de tempo (5h/hoje/semana/mês).
struct WindowMiniCard: View {
    let window: WindowUsage
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(window.label.uppercased()).font(.caption2).bold().foregroundStyle(.secondary)
            Text(Format.cost(window.totals.cost)).font(.title3).bold().monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text("\(Format.tokens(window.totals.totalTokens)) tokens").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.platformControlBackground))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.secondary.opacity(0.14), lineWidth: 1))
    }
}

// MARK: - Tela

struct TokenUsageView: View {
    @StateObject private var vm = TokenUsageViewModel()

    var body: some View {
        Group {
            if vm.isLoading && !vm.loaded {
                ProgressView("Lendo logs de uso…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !vm.report.hasData {
                emptyState
            } else {
                dashboard
            }
        }
        .navigationTitle("Uso de Tokens")
        .platformSubtitle("Painel unificado — Claude Code, Codex e outras CLIs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { vm.load() } label: { Label("Atualizar", systemImage: "arrow.clockwise") }
                    .disabled(vm.isLoading)
            }
        }
        .onAppear { if !vm.loaded { vm.load() } }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar.xaxis").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("Nenhum uso encontrado").font(.headline)
            Text("Não há logs em ~/.claude/projects nem ~/.codex/sessions.")
                .font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                kpiRow
                providerChips
                limitsSection
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) { dailyCard.frame(minWidth: 420); providerCard.frame(width: 300) }
                    VStack(spacing: 16) { dailyCard; providerCard }
                }
                modelCard
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        UsageTable(title: "Por modelo", slices: vm.report.byModel, colorFor: modelColor)
                        UsageTable(title: "Por projeto", slices: Array(vm.report.byProject.prefix(12)), colorFor: { _ in Theme.accent })
                    }
                    VStack(spacing: 16) {
                        UsageTable(title: "Por modelo", slices: vm.report.byModel, colorFor: modelColor)
                        UsageTable(title: "Por projeto", slices: Array(vm.report.byProject.prefix(12)), colorFor: { _ in Theme.accent })
                    }
                }
                disclaimer
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: KPIs

    private var kpiRow: some View {
        let o = vm.report.overall
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
            StatTile(title: "Custo estimado (API)", value: Format.cost(o.cost),
                     systemImage: "dollarsign.circle.fill", tint: .green)
            StatTile(title: "Tokens totais", value: Format.tokens(o.totalTokens),
                     systemImage: "number.circle.fill", tint: Theme.accent)
            StatTile(title: "Mensagens", value: Format.count(o.messages),
                     systemImage: "bubble.left.and.bubble.right.fill", tint: .blue)
            StatTile(title: "Modelos usados", value: "\(vm.report.byModel.count)",
                     systemImage: "cpu.fill", tint: .pink)
        }
    }

    @ViewBuilder
    private var limitsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Limites e janelas").font(.title3).bold()

            if !vm.report.rateWindows.isEmpty {
                ChartCard(title: "Cotas das CLIs", subtitle: "Quanto você já usou na janela atual") {
                    VStack(spacing: 14) {
                        ForEach(vm.report.rateWindows) { QuotaBar(window: $0) }
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(vm.report.windows) { WindowMiniCard(window: $0) }
            }
        }
    }

    private var providerChips: some View {
        HStack(spacing: 10) {
            ForEach(vm.report.byProvider) { p in
                HStack(spacing: 7) {
                    Circle().fill(providerColor(p.label)).frame(width: 9, height: 9)
                    Text(p.label).font(.subheadline).bold()
                    Text(Format.cost(p.totals.cost)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(providerColor(p.label).opacity(0.12)))
            }
            Spacer()
        }
    }

    // MARK: Gráficos

    private var dailyCard: some View {
        ChartCard(title: "Custo por dia", subtitle: "Empilhado por provedor (US$)") {
            let data = recentDaily
            Chart(data) { point in
                BarMark(
                    x: .value("Dia", point.date, unit: .day),
                    y: .value("Custo", point.cost)
                )
                .foregroundStyle(by: .value("Provedor", point.provider))
                .cornerRadius(3)
            }
            .chartForegroundStyleScale(domain: vm.report.providers,
                                       range: vm.report.providers.map(providerColor))
            .chartLegend(.hidden)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { value in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            } }
            .frame(height: 220)
        }
    }

    private var providerCard: some View {
        ChartCard(title: "Por provedor", subtitle: "Participação no custo") {
            ZStack {
                Chart(vm.report.byProvider) { s in
                    SectorMark(
                        angle: .value("Custo", s.totals.cost),
                        innerRadius: .ratio(0.62),
                        angularInset: 2
                    )
                    .cornerRadius(4)
                    .foregroundStyle(by: .value("Provedor", s.label))
                }
                .chartForegroundStyleScale(domain: vm.report.providers,
                                           range: vm.report.providers.map(providerColor))
                .chartLegend(.hidden)
                .frame(height: 180)

                VStack(spacing: 2) {
                    Text(Format.cost(vm.report.overall.cost))
                        .font(.title3).bold().monospacedDigit()
                    Text("total").font(.caption2).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(vm.report.byProvider) { s in
                    HStack(spacing: 7) {
                        Circle().fill(providerColor(s.label)).frame(width: 9, height: 9)
                        Text(s.label).font(.caption)
                        Spacer()
                        Text(Format.cost(s.totals.cost)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var modelCard: some View {
        let top = Array(vm.report.byModel.prefix(8))
        return ChartCard(title: "Custo por modelo", subtitle: "Top \(top.count)") {
            Chart(top) { s in
                BarMark(
                    x: .value("Custo", s.totals.cost),
                    y: .value("Modelo", s.label)
                )
                .foregroundStyle(modelColor(s.label).gradient)
                .cornerRadius(4)
                .annotation(position: .trailing, alignment: .leading) {
                    Text(Format.cost(s.totals.cost))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .chartXAxis(.hidden)
            .frame(height: CGFloat(top.count) * 34 + 10)
        }
    }

    // MARK: Dados dos gráficos

    private var recentDaily: [DailyProviderCost] {
        guard let maxDate = vm.report.dailyByProvider.map(\.date).max() else { return [] }
        let cutoff = Calendar.current.date(byAdding: .day, value: -45, to: maxDate) ?? maxDate
        return vm.report.dailyByProvider.filter { $0.date >= cutoff }
    }

    private var disclaimer: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
            Text("Lido dos logs locais de cada CLI. Custo é **estimativa equivalente à API** (assinaturas não cobram por token). Preços do OpenAI são aproximados. Cache: escrita 1,25× / leitura 0,1×.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }
}

// MARK: - Componentes

struct StatTile: View {
    let title: String
    let value: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: systemImage).font(.title2).foregroundStyle(tint)
            Text(value).font(.title).bold().monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.platformControlBackground))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(tint.opacity(0.22), lineWidth: 1))
    }
}

struct ChartCard<Content: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.platformControlBackground))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.secondary.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.05), radius: 5, y: 2)
    }
}

struct UsageTable: View {
    let title: String
    let slices: [UsageSlice]
    let colorFor: (String) -> Color

    private var maxCost: Double { slices.map(\.totals.cost).max() ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if slices.isEmpty {
                Text("Sem dados").font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(slices) { s in
                        row(s)
                        if s.id != slices.last?.id { Divider() }
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.platformControlBackground))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.secondary.opacity(0.14), lineWidth: 1))
    }

    private func row(_ s: UsageSlice) -> some View {
        let frac = maxCost > 0 ? s.totals.cost / maxCost : 0
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(s.label).font(.subheadline).bold().lineLimit(1).truncationMode(.middle)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.15))
                        Capsule().fill(colorFor(s.label).gradient)
                            .frame(width: max(3, geo.size.width * frac))
                    }
                }
                .frame(height: 5)
                Text("\(Format.tokens(s.totals.totalTokens)) tokens · \(Format.count(s.totals.messages)) msgs")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text(Format.cost(s.totals.cost))
                .font(.subheadline.monospacedDigit()).bold()
                .frame(minWidth: 72, alignment: .trailing)
        }
        .padding(.vertical, 9)
    }
}

// MARK: - Formatação

enum Format {
    static func tokens(_ n: Int) -> String {
        let d = Double(n)
        if d >= 1_000_000_000 { return String(format: "%.2fB", d / 1_000_000_000) }
        if d >= 1_000_000 { return String(format: "%.1fM", d / 1_000_000) }
        if d >= 1_000 { return String(format: "%.1fK", d / 1_000) }
        return "\(n)"
    }

    static func count(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = "."
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    static func cost(_ v: Double) -> String {
        if v >= 1000 { return String(format: "US$ %.0f", v) }
        return String(format: "US$ %.2f", v)
    }

    static func pct(_ v: Double) -> String { String(format: "%.0f%%", v) }

    static func untilReset(_ date: Date?) -> String {
        guard let date else { return "" }
        let s = Int(date.timeIntervalSinceNow)
        if s <= 0 { return "resetando…" }
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d >= 1 { return "reseta em \(d)d \(h)h" }
        if h >= 1 { return "reseta em \(h)h \(m)min" }
        return "reseta em \(m)min"
    }
}
