import SwiftUI

/// Barra fixa no topo da tela do Instagram com tudo que roda em segundo plano.
/// Cada segmento observa só o próprio serviço (não redesenha a tela à toa) e,
/// clicado, abre os detalhes e controles.
struct IGStatusBar: View {
    var body: some View {
        HStack(spacing: 0) {
            IGPhotosSegment()
            divider
            IGCountsSegment()
            divider
            IGLookupSegment()
            divider
            IGWatchSegment()
            IGQueueSegment()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var divider: some View {
        Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1, height: 14)
    }
}

/// Um segmento: ícone (ou spinner) + texto curto, clicável com popover.
private struct IGSegment<Panel: View>: View {
    let icon: String
    var tint: Color = .secondary
    var busy = false
    var alert = false
    let text: String
    let tip: String
    @ViewBuilder let panel: () -> Panel
    @State private var open = false
    @State private var hover = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                if busy {
                    ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 12, height: 12)
                } else {
                    Image(systemName: icon).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(alert ? IGStyle.lost : tint)
                }
                Text(text).font(.system(size: 11, weight: .medium)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(alert ? IGStyle.lost : .primary.opacity(0.8))
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .igTip(tip)
        .popover(isPresented: $open, arrowEdge: .bottom) { panel() }
    }
}

private struct IGPhotosSegment: View {
    @ObservedObject private var dir = IGProfileDirectory.shared
    @ObservedObject private var pre = IGAvatarPrefetch.shared

    var body: some View {
        let cached = dir.cachedAvatarCount, total = dir.avatarTotal
        IGSegment(icon: "photo.stack", tint: cached >= total ? IGStyle.gained : .secondary, busy: pre.active,
                  text: pre.active ? "Fotos \(pre.done)/\(pre.total)" : "Fotos \(cached)/\(total)",
                  tip: "Fotos de perfil salvas no Mac. Baixadas logo após cada sync, sem usar a sua sessão.") {
            IGProfileFetchPanel()
        }
    }
}

private struct IGCountsSegment: View {
    @ObservedObject private var w = IGCountsWorker.shared

    var body: some View {
        let busy: Bool = { if case .running = w.state { return true }; return false }()
        IGSegment(icon: "person.3.sequence.fill", tint: w.never == 0 ? IGStyle.gained : .secondary, busy: busy,
                  alert: { if case .backoff = w.state { return true }; return false }(),
                  text: text,
                  tip: "Seguidores/seguindo/posts de cada conta, uma a cada 20–40 s, renovados ~a cada 30 dias. Sem login.") {
            IGProfileFetchPanel()
        }
    }

    private var text: String {
        switch w.state {
        case .paused: return "Seguidores · pausado"
        case .backoff(let d): return "Seguidores · espera até \(d.formatted(date: .omitted, time: .shortened))"
        case .idle(let next) where w.never == 0: return next.map { "Seguidores em dia · próx. \(IGFmt.day($0))" } ?? "Seguidores em dia"
        default: return "Seguidores \(w.fresh)/\(w.total)"
        }
    }
}

private struct IGLookupSegment: View {
    @ObservedObject private var f = IGProfileFetcher.shared

    var body: some View {
        IGSegment(icon: icon, tint: f.pendingCount == 0 ? IGStyle.gained : .secondary,
                  busy: f.state == .running,
                  alert: { switch f.state { case .needsLogin, .broken, .cooling: return true; default: return false } }(),
                  text: text,
                  tip: "Verifica, com a sua sessão, se quem saiu te bloqueou ou desativou a conta. Clique para controlar.") {
            IGProfileFetchPanel()
        }
    }

    private var icon: String {
        switch f.state {
        case .paused: return "pause.circle.fill"
        case .needsLogin: return "person.crop.circle.badge.exclamationmark"
        case .broken: return "exclamationmark.octagon.fill"
        case .stopped: return "stop.circle"
        default: return "hand.raised.fill"
        }
    }

    private var text: String {
        switch f.state {
        case .running: return "Bloqueios · verificando \(f.remaining)"
        case .paused: return "Bloqueios · pausado"
        case .needsLogin: return "Bloqueios · entre no Instagram"
        case .broken: return "Bloqueios · parado"
        case .stopped: return "Bloqueios · cancelado"
        case .cooling: return "Bloqueios · aguardando"
        case .dailyLimit: return "Bloqueios · limite de hoje"
        case .waitingDownload: return "Bloqueios · após o download"
        case .idle: return f.remaining > 0 ? "Bloqueios · \(f.remaining) na fila" : "Bloqueios em dia"
        }
    }
}

private struct IGWatchSegment: View {
    @ObservedObject private var w = IGWatcher.shared

    var body: some View {
        IGSegment(icon: w.changedSinceSync ? "bell.badge.fill" : "dot.radiowaves.left.and.right",
                  tint: w.changedSinceSync ? IGStyle.magenta : .secondary,
                  busy: w.checking,
                  text: text,
                  tip: "A cada ~45 min confere os números do seu perfil e compara com a leitura logo após o último sync.") {
            IGProfileFetchPanel()
        }
    }

    private var text: String {
        if w.changedSinceSync {
            var parts: [String] = []
            if let d = w.followersDelta { parts.append("\(d > 0 ? "+" : "")\(d) seg.") }
            if let d = w.followingDelta { parts.append("\(d > 0 ? "+" : "")\(d) seguindo") }
            return "Mudou: " + parts.joined(separator: " ")
        }
        if let c = w.lastCheck { return "Sync: nada mudou · \(IGFmt.relative(c.at))" }
        return w.problem != nil ? "Sync: informe seu @" : "Sync: verificando…"
    }
}

private struct IGQueueSegment: View {
    @ObservedObject private var q = IGActionQueue.shared

    var body: some View {
        if !q.items.isEmpty || q.running != nil || q.halted != nil {
            HStack(spacing: 0) {
                Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1, height: 14)
                IGSegment(icon: "person.2.slash.fill", tint: IGStyle.lost, busy: q.running != nil,
                          alert: q.halted != nil, text: text,
                          tip: "Fila de seguir/deixar de seguir, uma por vez e com pausas. Clique para ver e controlar.") {
                    IGActionQueuePanel()
                }
            }
        }
    }

    private var text: String {
        switch q.state {
        case .running: return "Fila \(q.items.count) · @\(q.running ?? "")"
        case .waiting(let d): return "Fila \(q.items.count) · próx. \(d.formatted(.dateTime.hour().minute().second()))"
        case .paused: return "Fila \(q.items.count) · pausada"
        case .cooling(let d): return "Fila parada · volta \(d.formatted(date: .omitted, time: .shortened))"
        case .dailyLimit: return "Fila \(q.items.count) · amanhã"
        case .needsLogin: return "Fila · entre no Instagram"
        case .idle: return "Fila \(q.items.count)"
        }
    }
}
