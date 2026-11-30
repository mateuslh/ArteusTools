import SwiftUI

/// Cabeçalho de seção em caixa-alta, discreto.
struct SectionHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.caption2).bold()
            .foregroundStyle(.secondary)
            .padding(.top, 4)
    }
}

/// Descrição de uma configuração, usada nos botões de ajuda (ⓘ).
struct SettingInfo {
    let title: String
    let description: String
}

/// Botão ⓘ que mostra a explicação de uma configuração em um popover
/// (e como tooltip ao passar o mouse).
struct InfoButton: View {
    let info: SettingInfo
    @State private var showing = false

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(info.description)
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(info.title).font(.headline)
                Text(info.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(width: 300)
        }
    }
}

/// Barra inferior padronizada para ações primárias de uma ferramenta.
struct ToolFooter<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) { content }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .background(.bar)
    }
}
