import SwiftUI

/// Constantes visuais compartilhadas pelo app (identidade Arteus).
enum Theme {
    static let accent = Color(red: 0.38, green: 0.34, blue: 0.96)
    static let cyan = Color(red: 0.18, green: 0.72, blue: 0.90)
    static let violet = Color(red: 0.58, green: 0.31, blue: 0.96)
    static let brandGradient = LinearGradient(
        colors: [violet, accent, cyan],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let cardCornerRadius: CGFloat = 12
    static let iconCornerRatio: CGFloat = 0.26
}

/// Marca Arteus: três órbitas conectadas, construída com formas nativas.
struct ArteusMark: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Theme.brandGradient)
            Circle()
                .trim(from: 0.08, to: 0.68)
                .stroke(.white.opacity(0.95), style: StrokeStyle(lineWidth: size * 0.085, lineCap: .round))
                .padding(size * 0.22)
                .rotationEffect(.degrees(-22))
            Circle()
                .fill(.white)
                .frame(width: size * 0.16, height: size * 0.16)
                .offset(x: size * 0.18, y: -size * 0.17)
            Circle()
                .fill(.white.opacity(0.72))
                .frame(width: size * 0.09, height: size * 0.09)
                .offset(x: -size * 0.19, y: size * 0.16)
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.accent.opacity(0.32), radius: size * 0.12, y: size * 0.06)
        .accessibilityHidden(true)
    }
}

/// Ícone padrão de ferramenta: quadrado arredondado com gradiente + símbolo,
/// no estilo dos Ajustes do Sistema do macOS.
struct ToolIcon: View {
    let systemImage: String
    let tint: Color
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * Theme.iconCornerRatio, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
            )
            .shadow(color: tint.opacity(0.35), radius: 2, y: 1)
    }
}
