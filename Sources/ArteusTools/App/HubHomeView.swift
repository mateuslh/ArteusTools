import SwiftUI

/// Tela inicial (hub): mostra todas as ferramentas em cartões clicáveis.
struct HubHomeView: View {
    @EnvironmentObject private var registry: ToolRegistry
    @EnvironmentObject private var app: AppState

    private let columns = [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                banner

                ForEach(registry.populatedCategories) { category in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(category.label)
                            .font(.title3).bold()
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                            ForEach(registry.tools(in: category), id: \.id) { tool in
                                ToolCard(tool: tool) { app.open(tool) }
                            }
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Início")
    }

    private var banner: some View {
        HStack(spacing: 16) {
            ArteusMark(size: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text("Arteus Tools").font(.largeTitle).bold()
                Text("Suas ferramentas de sistema em um só lugar. Escolha uma para começar.")
                    .font(.title3).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.bottom, 4)
    }
}

/// Cartão de uma ferramenta na home.
struct ToolCard: View {
    let tool: any Tool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ToolIcon(systemImage: tool.systemImage, tint: tool.tint, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.title).font(.headline)
                    Text(tool.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                    .fill(Color.platformControlBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                    .strokeBorder(hovering ? tool.tint.opacity(0.6) : Color.secondary.opacity(0.15),
                                  lineWidth: 1)
            )
            .shadow(color: .black.opacity(hovering ? 0.12 : 0.05),
                    radius: hovering ? 8 : 3, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}
