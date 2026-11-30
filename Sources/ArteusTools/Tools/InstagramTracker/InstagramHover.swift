import AppKit
import SwiftUI

// MARK: - Tooltip compacto (janela própria, material nativo de tooltip)

/// Uma janelinha sem borda, do tamanho exato do conteúdo, perto do cursor.
/// Aparece rápido (~0,25 s), ao contrário do `.help` do macOS (~1 s), e sem a
/// seta/margens de um popover.
@MainActor
final class IGTooltip {
    static let shared = IGTooltip()
    private var panel: NSPanel?
    private var owner: UUID?

    func show<V: View>(_ view: V, width: CGFloat, owner id: UUID) {
        owner = id
        let host = NSHostingView(rootView: view.frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true))
        host.frame.size.width = width
        let size = host.fittingSize

        let effect = NSVisualEffectView()
        effect.material = .toolTip
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 7
        effect.layer?.masksToBounds = true
        effect.addSubview(host)
        host.frame = CGRect(origin: .zero, size: size)

        let p = panel ?? makePanel()
        p.contentView = effect
        // Abaixo e à direita do cursor; se não couber, vira para o outro lado.
        let mouse = NSEvent.mouseLocation
        var origin = CGPoint(x: mouse.x + 12, y: mouse.y - size.height - 18)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })?.visibleFrame {
            if origin.x + size.width > screen.maxX - 6 { origin.x = mouse.x - size.width - 12 }
            if origin.y < screen.minY + 6 { origin.y = mouse.y + 18 }
            origin.x = max(origin.x, screen.minX + 6)
        }
        p.setFrame(CGRect(origin: origin, size: size), display: true)
        p.orderFrontRegardless()
    }

    func hide(owner id: UUID) {
        guard owner == id else { return }
        panel?.orderOut(nil)
        owner = nil
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = true
        p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel = p
        return p
    }
}

struct IGHoverTip<Tip: View>: ViewModifier {
    var delay: Double = 0.25
    /// false = não mostra nada (evita balão vazio).
    var enabled = true
    var width: CGFloat = 240
    @ViewBuilder let tip: () -> Tip
    @State private var hovering = false
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onHover { h in
                hovering = h
                guard enabled else { return }
                if h {
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(delay))
                        if hovering { IGTooltip.shared.show(tip(), width: width, owner: id) }
                    }
                } else {
                    IGTooltip.shared.hide(owner: id)
                }
            }
            .onDisappear { hovering = false; IGTooltip.shared.hide(owner: id) }
    }
}

enum IGTipMetrics {
    static let maxWidth: CGFloat = 250
    /// Largura justa do texto (curto = estreito), limitada para quebrar linha.
    static func width(_ lines: [(String, NSFont)], extra: CGFloat = 0) -> CGFloat {
        let w = lines.map { ($0.0 as NSString).size(withAttributes: [.font: $0.1]).width }.max() ?? 0
        return min(ceil(w) + extra + 2, maxWidth + extra)
    }
}

extension View {
    /// Tooltip de texto.
    func igTip(_ text: String?) -> some View {
        let t = text ?? ""
        let w = IGTipMetrics.width([(t, .systemFont(ofSize: 11.5))], extra: 16)
        return modifier(IGHoverTip(enabled: !t.isEmpty, width: w) {
            Text(t).font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8).padding(.vertical, 5)
        })
    }

    /// Tooltip com título + explicação.
    func igTip(_ title: String, _ detail: String, icon: String? = nil, color: Color = .primary) -> some View {
        let w = IGTipMetrics.width([(title, .systemFont(ofSize: 11.5, weight: .semibold)), (detail, .systemFont(ofSize: 11))],
                                   extra: 16 + (icon == nil ? 0 : 20))
        return modifier(IGHoverTip(width: w) {
            HStack(alignment: .top, spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11.5)).foregroundStyle(color).frame(width: 14) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 11.5, weight: .semibold))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        })
    }
}

// MARK: - Cartão do perfil (passar o mouse na foto)

struct IGProfileHoverCard: View {
    let username: String
    @ObservedObject private var dir = IGProfileDirectory.shared

    var body: some View {
        let p = dir.profile(username)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                IGAvatar(username: username, size: 38, hoverCard: false)
                    .padding(1.5)
                    .background(Circle().fill(Color.platformWindowBackground))
                    .padding(1.5)
                    .background(Circle().fill(IGStyle.gradient))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        Text("@\(username)").font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        IGAccountMarks(profile: p, size: 10, tips: false)
                    }
                    if let n = p?.displayName { Text(n).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
                    if let c = p?.category { Text(c).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1) }
                }
            }
            if let p, p.followerCount != nil || p.postCount != nil {
                HStack(spacing: 14) {
                    num(p.postCount, "posts")
                    num(p.followerCount, "seguidores")
                    num(p.followingCount, "seguindo")
                }
            }
            if let bio = p?.biography?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                Text(bio).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            }
            if p?.unavailable == true {
                Label("Perfil não encontrado", systemImage: "person.fill.questionmark")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else if p == nil || (p?.picURL == nil && p?.checkedAt == nil) {
                Label("Ainda sem dados do perfil", systemImage: "hourglass")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(10)
    }

    @ViewBuilder private func num(_ n: Int?, _ label: String) -> some View {
        if let n {
            VStack(alignment: .leading, spacing: 0) {
                Text(IGNum.compact(n)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - O que cada tag significa

enum IGExplain {
    static func badge(_ text: String) -> String? {
        switch text {
        case "Mútuo", "Mútuo · vocês se seguem": return "Vocês se seguem: ela te segue e você segue ela."
        case "Você ainda segue": return "Parou de te seguir, mas você continua seguindo essa conta."
        case "Voltou a te seguir": return "Saiu em uma listagem, mas te segue de novo na mais recente."
        case "Já saiu": return "Começou a te seguir e, numa listagem seguinte, já não segue mais."
        case "Você não segue": return "Te segue, mas você não segue de volta."
        case "Te segue · você não segue": return "Te segue, mas você não segue de volta."
        case "Não te segue de volta": return "Você segue, mas essa conta não te segue."
        case "Sem relação atual": return "Nenhum dos dois segue o outro na listagem mais recente."
        case "Te bloqueou?":
            return "O perfil aparece para quem não está logado, mas não para a sua conta. É o sinal de bloqueio."
        case "Conta sumiu":
            return "Nem a sua conta nem um visitante sem login acham o perfil: desativado, apagado ou trocou de @. Provavelmente não foi unfollow."
        case let t where t.hasPrefix("Relação disponível"): return "Importe seguidores e seguindo para saber a relação entre vocês."
        default: return nil
        }
    }

    static func event(_ k: IGEventKind) -> String {
        switch k {
        case .gainedFollower: return "Apareceu na sua lista de seguidores entre duas listagens."
        case .lostFollower: return "Sumiu da sua lista de seguidores entre duas listagens."
        case .startedFollowing: return "Você passou a seguir essa conta entre duas listagens."
        case .stoppedFollowing: return "Você deixou de seguir essa conta entre duas listagens."
        case .renamed: return "Mesma conta (mesmo ID), com outro @. Não conta como saída."
        }
    }
}
