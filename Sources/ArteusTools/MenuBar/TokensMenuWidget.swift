import SwiftUI

@MainActor
final class TokensMenuViewModel: ObservableObject {
    @Published var report = TokenUsageReport()
    @Published var loading = false
    @Published var lastUpdated: Date?

    func load() {
        guard !loading else { return }
        loading = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                let r = TokenUsageService.generate()
                SnapshotPublisher.publishIfEnabled(report: r)
                return r
            }.value
            report = result
            loading = false
            lastUpdated = Date()
        }
    }

    func loadIfNeeded() {
        guard lastUpdated == nil || Date().timeIntervalSince(lastUpdated!) > 300 else { return }
        load()
    }
}

struct TokensMenuBarLabel: View {
    let report: TokenUsageReport
    let loading: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: loading ? "arrow.triangle.2.circlepath" : "sparkles")
                .symbolRenderingMode(.hierarchical)
            if report.hasData {
                Text(summary).font(.system(.caption, design: .rounded, weight: .semibold))
            }
        }
        .help("Arteus · participação no gasto estimado por provedor")
    }

    private var summary: String {
        let claude = share("Claude Code")
        let codex = share("Codex")
        return "CL \(claude)% · CX \(codex)%"
    }

    private func share(_ provider: String) -> Int {
        guard report.overall.cost > 0,
              let slice = report.byProvider.first(where: { $0.label == provider }) else { return 0 }
        return Int((slice.totals.cost / report.overall.cost * 100).rounded())
    }
}

/// Conteúdo do menu da barra: uso de tokens.
struct TokensMenuWidget: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var vm: TokensMenuViewModel

    var body: some View {
        VStack(spacing: 0) {
            hero
            VStack(alignment: .leading, spacing: 14) {
                if vm.report.hasData {
                    providerSection
                    if !vm.report.rateWindows.isEmpty {
                        Divider()
                        quotaSection
                    }
                    Divider()
                    windowsSection
                } else if vm.loading {
                    HStack { Spacer(); ProgressView("Lendo seus logs…"); Spacer() }
                        .padding(.vertical, 28)
                } else {
                    ContentUnavailableView("Sem dados de uso", systemImage: "chart.bar.xaxis")
                        .frame(height: 120)
                }
                footer
            }
            .padding(16)
        }
        .frame(width: 390)
        .background(.ultraThinMaterial)
        .onAppear { vm.loadIfNeeded() }
    }

    private var hero: some View {
        HStack(spacing: 12) {
            ArteusMark(size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("Arteus Pulse").font(.headline)
                Text("IA, custos e limites em um só lugar")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if vm.loading {
                ProgressView().controlSize(.small)
            } else {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Format.cost(vm.report.overall.cost))
                        .font(.headline.monospacedDigit())
                    Text("custo estimado").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [Theme.violet.opacity(0.16), Theme.cyan.opacity(0.09), .clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay(alignment: .bottom) { Divider() }
    }

    private var providerSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("PROVEDORES").font(.caption2.bold()).foregroundStyle(.secondary)
                Spacer()
                Text("participação no gasto").font(.caption2).foregroundStyle(.tertiary)
            }
            HStack(spacing: 10) {
                ProviderUsageCard(slice: provider("Claude Code"), totalCost: vm.report.overall.cost)
                ProviderUsageCard(slice: provider("Codex"), totalCost: vm.report.overall.cost)
            }
        }
    }

    private var quotaSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Cotas oficiais", systemImage: "checkmark.seal.fill")
                    .font(.caption.bold()).foregroundStyle(Theme.cyan)
                Spacer()
                Text("reportadas pela CLI").font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(vm.report.rateWindows) { QuotaBar(window: $0) }
            Text("O Claude Code não grava a porcentagem da assinatura nos logs locais.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var windowsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("JANELAS DE USO").font(.caption2.bold()).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(windowsToShow) { window in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(shortLabel(window.label)).font(.caption2).foregroundStyle(.secondary)
                        Text(Format.cost(window.totals.cost))
                            .font(.subheadline.bold().monospacedDigit())
                        Text(Format.tokens(window.totals.totalTokens))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(9)
                    .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                    app.selection = "token-usage"
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Abrir painel", systemImage: "macwindow")
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            Spacer()
            if let date = vm.lastUpdated {
                Text(date, style: .relative).font(.caption2).foregroundStyle(.tertiary)
            }
            Button {
                vm.load()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(vm.loading)
            .help("Atualizar agora")
        }
    }

    private func provider(_ name: String) -> UsageSlice {
        vm.report.byProvider.first(where: { $0.label == name })
            ?? UsageSlice(label: name, totals: UsageTotals())
    }

    private func shortLabel(_ label: String) -> String {
        switch label {
        case "Últimas 5h": return "5 HORAS"
        case "7 dias": return "7 DIAS"
        case "Este mês": return "MÊS"
        default: return label.uppercased()
        }
    }

    private var windowsToShow: [WindowUsage] {
        vm.report.windows.filter { ["Últimas 5h", "7 dias", "Este mês"].contains($0.label) }
    }
}

private struct ProviderUsageCard: View {
    let slice: UsageSlice
    let totalCost: Double

    private var share: Double {
        totalCost > 0 ? slice.totals.cost / totalCost : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.caption.bold())
                    .foregroundStyle(color)
                    .frame(width: 22, height: 22)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                Text(displayName).font(.subheadline.bold()).lineLimit(1)
                Spacer()
                Text("\(Int((share * 100).rounded()))%")
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(color)
            }
            ProgressView(value: share).tint(color)
            HStack {
                Text(Format.cost(slice.totals.cost)).font(.caption.bold().monospacedDigit())
                Spacer()
                Text(Format.tokens(slice.totals.totalTokens)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity)
        .background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(color.opacity(0.18)))
    }

    private var displayName: String { slice.label == "Claude Code" ? "Claude" : slice.label }
    private var color: Color { providerColor(slice.label) }
    private var symbol: String { slice.label == "Claude Code" ? "sparkle" : "chevron.left.forwardslash.chevron.right" }
}
