import Charts
import SwiftUI

// MARK: - Estilo

enum IGStyle {
    static let purple = Color(red: 0.45, green: 0.24, blue: 0.88)
    static let magenta = Color(red: 0.88, green: 0.20, blue: 0.50)
    static let orange = Color(red: 0.98, green: 0.53, blue: 0.25)
    static let gradient = LinearGradient(colors: [purple, magenta, orange],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)

    static let followers = magenta
    static let following = purple
    static let mutual = purple
    static let lost = Color(red: 0.92, green: 0.26, blue: 0.32)
    static let gained = Color(red: 0.15, green: 0.70, blue: 0.44)
    static let notBack = orange
    static let fans = Color(red: 0.10, green: 0.60, blue: 0.76)

    static func color(_ k: IGEventKind) -> Color {
        switch k {
        case .gainedFollower: return gained
        case .lostFollower: return lost
        case .startedFollowing: return .blue
        case .stoppedFollowing: return .gray
        case .renamed: return .indigo
        }
    }

    static func icon(_ k: IGEventKind) -> String {
        switch k {
        case .gainedFollower: return "person.fill.badge.plus"
        case .lostFollower: return "person.fill.badge.minus"
        case .startedFollowing: return "plus.circle.fill"
        case .stoppedFollowing: return "minus.circle.fill"
        case .renamed: return "at.circle.fill"
        }
    }
}

enum IGFmt {
    static func day(_ d: Date) -> String {
        let sameYear = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year)
        return sameYear
            ? d.formatted(.dateTime.day().month(.abbreviated))
            : d.formatted(.dateTime.day().month(.abbreviated).year())
    }

    static func dayLong(_ d: Date) -> String { d.formatted(date: .long, time: .omitted) }
    static func range(_ a: Date, _ b: Date) -> String { "entre \(day(a)) e \(day(b))" }
    static func relative(_ d: Date) -> String { d.formatted(.relative(presentation: .named)) }
    static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    static func duration(from a: Date, to b: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: a, to: b)
        var parts: [String] = []
        if let y = c.year, y > 0 { parts.append(y == 1 ? "1 ano" : "\(y) anos") }
        if let m = c.month, m > 0 { parts.append(m == 1 ? "1 mês" : "\(m) meses") }
        if parts.isEmpty {
            let d = c.day ?? 0
            return d < 1 ? "menos de 1 dia" : (d == 1 ? "1 dia" : "\(d) dias")
        }
        return parts.joined(separator: " e ")
    }
}

struct IGCard: ViewModifier {
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.platformControlBackground))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07)))
            .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
    }
}

extension View {
    func igCard(padding: CGFloat = 18) -> some View { modifier(IGCard(padding: padding)) }
}

func igOpenProfile(_ username: String) {
    if let url = URL(string: "https://www.instagram.com/\(username)") { Platform.open(url) }
}

func igCopy(_ username: String) {
    Platform.copy("@\(username)")
}

// MARK: - Peças pequenas

struct IGAvatar: View {
    let username: String
    var size: CGFloat = 32
    /// Cartão do perfil ao passar o mouse.
    var hoverCard = true
    @State private var fetched: NSImage?
    @ObservedObject private var dir = IGProfileDirectory.shared

    private static let palette: [[Color]] = [
        [.pink, .orange], [.purple, .pink], [.blue, .purple], [.teal, .blue],
        [.orange, .yellow], [.indigo, .cyan], [.mint, .teal], [.red, .pink],
    ]

    private var colors: [Color] {
        var h: UInt64 = 5381
        for b in username.utf8 { h = (h &* 33) &+ UInt64(b) }
        return Self.palette[Int(h % UInt64(Self.palette.count))]
    }

    private var initial: String {
        username.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "@"
    }

    var body: some View {
        Group {
        if let img = fetched ?? dir.cachedImage(username) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        } else {
            Circle()
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
                .overlay(Text(initial)
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white))
        }
        }
        // Só baixa quando aparece na tela; se sair antes da vez, não baixa.
        .modifier(IGHoverTip(delay: 0.35, enabled: hoverCard, width: 230) {
            IGProfileHoverCard(username: username)
        })
        .igForce { if hoverCard { IGPeek.shared.showPhoto(username) } }
        // Recomeça quando chega um link de foto novo (ex.: perfil completado ao fundo).
        .task(id: "\(username)|\(dir.profile(username)?.picURL ?? "")") {
            fetched = nil
            // Foto salva: lê do disco fora da thread principal.
            if let img = await dir.loadImage(username) { fetched = img }
            if Task.isCancelled { return }
            // Visível: contagens/nome/foto (sem login) passam na frente; e a busca com sessão, se precisar.
            IGCountsWorker.shared.prioritize(username)
            await IGProfileFetcher.shared.ensure(username)
            if Task.isCancelled { return }
            if let img = await dir.fetchAvatar(username) {
                withAnimation(.easeOut(duration: 0.2)) { fetched = img }
            }
        }
    }
}

struct IGDeltaPill: View {
    let delta: Int
    var positiveIsGood = true
    var onDark = false

    var body: some View {
        let good = (delta > 0) == positiveIsGood
        let color: Color = onDark ? .white : (good ? IGStyle.gained : IGStyle.lost)
        HStack(spacing: 3) {
            Image(systemName: delta > 0 ? "arrow.up.right" : "arrow.down.right").font(.caption2.bold())
            Text(delta > 0 ? "+\(delta)" : "\(delta)").font(.caption.bold()).monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(color)
        .background(Capsule().fill(onDark ? Color.white.opacity(0.22) : color.opacity(0.13)))
        .igTip("\(delta > 0 ? "+" : "")\(delta) desde a listagem anterior")
    }
}

struct IGBadge: View {
    let text: String
    let color: Color
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(color)
        .background(Capsule().fill(color.opacity(0.13)))
        .igTip(IGExplain.badge(text))
    }
}

struct IGFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

struct IGUserChip: View {
    let username: String
    let onSelect: (String) -> Void
    @State private var hover = false

    var body: some View {
        Button { onSelect(username) } label: {
            HStack(spacing: 5) {
                IGAvatar(username: username, size: 18)
                Text("@\(username)").font(.caption.weight(.medium)).lineLimit(1)
                IGAccountMarks(profile: IGProfileDirectory.shared.profile(username), size: 9)
            }
            .padding(.leading, 3)
            .padding(.trailing, 9)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(hover ? 0.11 : 0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .igPeekable(username)
        .contextMenu { igContextMenu(username) }
    }
}

@ViewBuilder func igContextMenu(_ username: String) -> some View {
    Button("Pré-visualizar (Espaço)") { withAnimation(.spring(duration: 0.3)) { IGPeek.shared.shown = username } }
    Button("Abrir perfil no Instagram") { igOpenProfile(username) }
    Button("Copiar @\(username)") { igCopy(username) }
}

/// "Te bloqueou?" / "Conta sumiu", quando a verificação já rodou.
struct IGStatusBadge: View {
    let username: String
    @ObservedObject private var dir = IGProfileDirectory.shared

    var body: some View {
        let p = dir.profile(username)
        if p?.blockedYou == true {
            IGBadge(text: "Te bloqueou?", color: IGStyle.lost, icon: "hand.raised.fill")
        } else if p?.unavailable == true {
            IGBadge(text: "Conta sumiu", color: .secondary, icon: "person.fill.questionmark")
        }
    }
}

struct IGMiniRow: View {
    let username: String
    let detail: String?
    var detailColor: Color = .secondary
    let onSelect: (String) -> Void
    @State private var hover = false

    var body: some View {
        Button { onSelect(username) } label: {
            HStack(spacing: 8) {
                IGAvatar(username: username, size: 28)
                IGNameLabel(username: username, font: .callout)
                Spacer(minLength: 4)
                if let detail {
                    Text(detail).font(.caption2.weight(.semibold)).foregroundStyle(detailColor).lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hover ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .igPeekable(username)
        .contextMenu { igContextMenu(username) }
    }
}

// MARK: - Hero

struct IGHero: View {
    let snapshot: IGSnapshot
    let insights: IGInsights
    let onRefresh: () -> Void
    let onShowLost: () -> Void
    let onShowGained: () -> Void

    private var prev: IGSnapshot? { insights.previous }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    mainNumber
                    Spacer(minLength: 20)
                    stats
                }
                VStack(alignment: .leading, spacing: 18) {
                    mainNumber
                    stats
                }
            }
            HStack(spacing: 10) {
                chips
                Spacer(minLength: 8)
                Button(action: onRefresh) {
                    Label("Atualizar agora", systemImage: "arrow.clockwise")
                        .font(.callout.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.white))
                        .foregroundStyle(IGStyle.magenta)
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                }
                .buttonStyle(.plain)
                .help("Baixar uma nova listagem do Instagram")
            }
        }
        .foregroundStyle(.white)
        .padding(26)
        .background {
            IGStyle.gradient
                .overlay(alignment: .topTrailing) {
                    Circle().fill(.white.opacity(0.10)).frame(width: 300, height: 300).offset(x: 90, y: -150)
                }
                .overlay(alignment: .bottomLeading) {
                    Circle().fill(.white.opacity(0.07)).frame(width: 220, height: 220).offset(x: -70, y: 120)
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: IGStyle.magenta.opacity(0.30), radius: 18, y: 8)
    }

    private var mainNumber: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SEGUIDORES").font(.caption.bold()).tracking(1.4).opacity(0.85)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(snapshot.followersDate == nil ? "—" : snapshot.followers.count.formatted())
                    .font(.system(size: 60, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if let p = prev, p.followersDate != nil, snapshot.includesFollowers, snapshot.followers.count != p.followers.count {
                    IGDeltaPill(delta: snapshot.followers.count - p.followers.count, onDark: true)
                }
            }
            Text(updateText).font(.callout).opacity(0.88)
        }
    }

    private var updateText: String {
        guard let date = snapshot.followersDate else { return "Seguidores ainda não importados" }
        var t = "Seguidores coletados \(IGFmt.relative(date))"
        if snapshot.includesFollowers, let date = prev?.followersDate { t += " · comparados a \(IGFmt.day(date))" }
        return t
    }

    private var stats: some View {
        let following = snapshot.following.count
        let mutual = insights.mutualCount
        let reciprocity = following > 0 ? Double(mutual) / Double(following) : 0
        return HStack(spacing: 30) {
            heroStat("Seguindo", snapshot.followingDate == nil ? "—" : following.formatted(),
                     delta: prev.flatMap { $0.followingDate != nil && snapshot.includesFollowing ? following - $0.following.count : nil })
            heroStat("Mútuos", snapshot.hasBothLists ? mutual.formatted() : "—", delta: nil)
            heroStat("Reciprocidade", snapshot.hasBothLists ? IGFmt.pct(reciprocity) : "—", delta: nil)
        }
    }

    private func heroStat(_ label: String, _ value: String, delta: Int?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased()).font(.caption2.bold()).tracking(1.1).opacity(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                if let delta, delta != 0 {
                    Text(delta > 0 ? "+\(delta)" : "\(delta)").font(.caption.bold()).opacity(0.85)
                }
            }
        }
    }

    @ViewBuilder private var chips: some View {
        if !snapshot.includesFollowers {
            heroChip("Esta listagem atualizou apenas quem você segue", icon: "info.circle.fill", action: nil)
        } else if insights.previous?.followersDate == nil {
            heroChip("Primeira coleta de seguidores. Atualize depois para comparar", icon: "sparkles", action: nil)
        } else if let c = insights.latestChange {
            if !c.lostFollowers.isEmpty {
                heroChip("\(c.lostFollowers.count) pararam de te seguir", icon: "person.fill.badge.minus", action: onShowLost)
            }
            if !c.gainedFollowers.isEmpty {
                heroChip("\(c.gainedFollowers.count) novos seguidores", icon: "person.fill.badge.plus", action: onShowGained)
            }
            if c.lostFollowers.isEmpty && c.gainedFollowers.isEmpty {
                heroChip("Ninguém entrou ou saiu desde a última listagem", icon: "checkmark.seal.fill", action: nil)
            }
        } else {
            heroChip("Primeira listagem. Atualize mais tarde para ver quem entrou e saiu", icon: "sparkles", action: nil)
        }
    }

    private func heroChip(_ text: String, icon: String, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(text).lineLimit(1)
                if action != nil { Image(systemName: "chevron.right").font(.caption2.bold()) }
            }
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(.white.opacity(0.2)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.3)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(action != nil)
    }
}

// MARK: - Desde a última listagem

struct IGSinceLastCard: View {
    let insights: IGInsights
    let onSelect: (String) -> Void
    let onSeeAll: (IGTab) -> Void
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Desde a última listagem").font(.title3.bold())
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            if let c = insights.latestChange {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14, alignment: .top)], spacing: 14) {
                    if c.snapshot.includesFollowers, c.previous?.followersDate != nil {
                    IGChangeColumn(kind: .lostFollower, title: "Pararam de te seguir", users: c.lostFollowers,
                                   detail: { insights.currentFollowing.contains($0) ? ("você ainda segue", IGStyle.notBack) : nil },
                                   onSelect: onSelect, onSeeAll: { onSeeAll(.lost) })
                    IGChangeColumn(kind: .gainedFollower, title: "Novos seguidores", users: c.gainedFollowers,
                                   detail: { insights.latest?.followingDate == nil ? nil : (insights.currentFollowing.contains($0) ? ("mútuo", IGStyle.mutual) : ("você não segue", .secondary)) },
                                   onSelect: onSelect, onSeeAll: { onSeeAll(.gained) })
                    }
                    if c.snapshot.includesFollowing, c.previous?.followingDate != nil {
                    IGChangeColumn(kind: .stoppedFollowing, title: "Você deixou de seguir", users: c.stoppedFollowing,
                                   detail: { _ in nil }, onSelect: onSelect, onSeeAll: { onSeeAll(.history) })
                    IGChangeColumn(kind: .startedFollowing, title: "Você começou a seguir", users: c.startedFollowing,
                                   detail: { insights.currentFollowers.contains($0) ? ("te segue", IGStyle.gained) : nil },
                                   onSelect: onSelect, onSeeAll: { onSeeAll(.history) })
                    }
                }
                if !c.renames.isEmpty {
                    Label("\(c.renames.count) \(c.renames.count == 1 ? "conta trocou" : "contas trocaram") de @ (não contam como saída): "
                          + c.renames.prefix(3).map { "@\($0.from) → @\($0.to)" }.joined(separator: ", ")
                          + (c.renames.count > 3 ? "…" : ""),
                          systemImage: IGStyle.icon(.renamed))
                        .font(.callout).foregroundStyle(IGStyle.color(.renamed))
                        .onTapGesture { onSeeAll(.history) }
                }
            } else {
                HStack(spacing: 16) {
                    Image(systemName: "clock.arrow.2.circlepath")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(IGStyle.gradient)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(IGStyle.magenta.opacity(0.1)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Ainda não há com o que comparar").font(.headline)
                        Text("Esta é a primeira coleta das listas selecionadas. Importe essas listas novamente para descobrir o que mudou.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Atualizar agora", action: onRefresh).controlSize(.large)
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(Color.secondary.opacity(0.35)))
            }
        }
        .igCard(padding: 20)
    }

    private var subtitle: String {
        guard let c = insights.latestChange, let p = c.previous else {
            return "As mudanças aparecem a partir da segunda listagem"
        }
        let days = Calendar.current.dateComponents([.day], from: p.date, to: c.snapshot.date).day ?? 0
        let span = days < 1 ? "mesmo dia" : IGFmt.duration(from: p.date, to: c.snapshot.date)
        return "\(IGFmt.day(p.date)) → \(IGFmt.day(c.snapshot.date)) · \(span)"
    }
}

struct IGChangeColumn: View {
    let kind: IGEventKind
    let title: String
    let users: [String]
    let detail: (String) -> (String, Color)?
    let onSelect: (String) -> Void
    let onSeeAll: () -> Void
    private let limit = 5

    var body: some View {
        let color = IGStyle.color(kind)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: IGStyle.icon(kind))
                    .font(.callout.bold())
                    .foregroundStyle(color)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(color.opacity(0.14)))
                    .igTip(kind.rawValue, IGExplain.event(kind), icon: IGStyle.icon(kind), color: color)
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(users.count)")
                    .font(.title3.bold()).monospacedDigit()
                    .foregroundStyle(users.isEmpty ? Color.secondary : color)
            }
            if users.isEmpty {
                Text("Ninguém").font(.callout).foregroundStyle(.tertiary).padding(.vertical, 4)
            } else {
                VStack(spacing: 1) {
                    ForEach(users.prefix(limit), id: \.self) { u in
                        let d = detail(u)
                        IGMiniRow(username: u, detail: d?.0, detailColor: d?.1 ?? .secondary, onSelect: onSelect)
                    }
                }
                if users.count > limit {
                    Button("Ver todos (\(users.count))", action: onSeeAll).linkButtonStyle().font(.callout)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.18)))
    }
}

// MARK: - Métricas e gráficos

struct IGMetricCard: View {
    let title: String
    let value: Int
    let delta: Int?
    let icon: String
    let color: Color
    var positiveIsGood = true
    let series: [Int]
    var action: (() -> Void)? = nil
    /// Force Touch: espiar a lista deste número.
    var peekUsers: [String]? = nil
    var onPerson: ((String) -> Void)? = nil
    var isAvailable = true
    @State private var hover = false
    @State private var peeking = false

    var body: some View {
        Button { if !IGForce.shared.consumeTap() { action?() } } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.callout.bold())
                        .foregroundStyle(color)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color.opacity(0.14)))
                    Spacer()
                    if isAvailable, let delta, delta != 0 { IGDeltaPill(delta: delta, positiveIsGood: positiveIsGood) }
                }
                Text(isAvailable ? value.formatted() : "—")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                IGSparkline(values: isAvailable ? series : [], color: color).frame(height: 34)
            }
            .igCard(padding: 16)
            .scaleEffect(peeking ? 0.97 : (hover && action != nil ? 1.015 : 1))
            .animation(.snappy(duration: 0.18), value: hover)
            .animation(.snappy(duration: 0.18), value: peeking)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .igForce { if peekUsers != nil { peeking = true } }
        .igTip(peekUsers != nil ? "Clique para abrir · Force Touch para espiar" : nil)
        .popover(isPresented: $peeking, arrowEdge: .bottom) {
            IGListPeek(title: title, icon: icon, color: color, usernames: peekUsers ?? [],
                       onSelect: { u in peeking = false; onPerson?(u) },
                       onSeeAll: { peeking = false; action?() })
        }
    }
}

struct IGSparkline: View {
    let values: [Int]
    let color: Color

    var body: some View {
        if values.count < 2 {
            GeometryReader { g in
                Path { p in
                    p.move(to: CGPoint(x: 0, y: g.size.height / 2))
                    p.addLine(to: CGPoint(x: g.size.width, y: g.size.height / 2))
                }
                .stroke(color.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            }
        } else {
            let pts: [Double] = values.map(Double.init)
            let lo: Double = pts.min() ?? 0
            let hi: Double = pts.max() ?? 0
            let pad: Double = max(1, (hi - lo) * 0.2)
            let base: Double = lo - pad
            let fill = LinearGradient(colors: [color.opacity(0.28), color.opacity(0)], startPoint: .top, endPoint: .bottom)
            Chart(Array(pts.enumerated()), id: \.offset) { item in
                AreaMark(x: .value("i", item.offset), yStart: .value("base", base), yEnd: .value("v", item.element))
                    .foregroundStyle(fill)
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("i", item.offset), y: .value("v", item.element))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    .interpolationMethod(.catmullRom)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartYScale(domain: (lo - pad)...(hi + pad))
        }
    }
}

struct IGEvolutionCard: View {
    let series: [IGSeriesPoint]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Evolução").font(.title3.bold())
                    Text(series.count < 2 ? "Aparece a partir da segunda listagem" : "\(series.count) listagens")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 12) {
                    legend("Seguidores", IGStyle.followers, dashed: false)
                    legend("Seguindo", IGStyle.following, dashed: true)
                }
            }
            if series.count < 2 {
                VStack(spacing: 8) {
                    Image(systemName: "chart.line.uptrend.xyaxis").font(.system(size: 34)).foregroundStyle(.tertiary)
                    Text("Atualize de tempos em tempos para ver a curva").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 200)
                .background(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(Color.secondary.opacity(0.3)))
            } else {
                chart.frame(height: 220)
            }
        }
        .igCard(padding: 20)
    }

    private func legend(_ t: String, _ c: Color, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(c).frame(width: dashed ? 8 : 14, height: 3)
            if dashed { Capsule().fill(c).frame(width: 4, height: 3) }
            Text(t).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var chart: some View {
        let all: [Double] = series.flatMap { p in
            (p.hasFollowers ? [Double(p.followers)] : []) + (p.hasFollowing ? [Double(p.following)] : [])
        }
        let lo: Double = all.min() ?? 0
        let hi: Double = all.max() ?? 1
        let pad: Double = max(2, (hi - lo) * 0.15)
        let base: Double = lo - pad
        let fill = LinearGradient(colors: [IGStyle.followers.opacity(0.25), IGStyle.followers.opacity(0)],
                                  startPoint: .top, endPoint: .bottom)
        return Chart {
            ForEach(series) { p in
                let f = Double(p.followers)
                let g = Double(p.following)
                if p.hasFollowers {
                AreaMark(x: .value("Data", p.date), yStart: .value("Base", base), yEnd: .value("Seguidores", f))
                    .foregroundStyle(fill)
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Data", p.date), y: .value("Contas", f), series: .value("Lista", "Seguidores"))
                    .foregroundStyle(IGStyle.followers)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Data", p.date), y: .value("Contas", f))
                    .foregroundStyle(IGStyle.followers)
                    .symbolSize(28)
                }
                if p.hasFollowing {
                LineMark(x: .value("Data", p.date), y: .value("Contas", g), series: .value("Lista", "Seguindo"))
                    .foregroundStyle(IGStyle.following)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 4]))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Data", p.date), y: .value("Contas", g))
                    .foregroundStyle(IGStyle.following)
                    .symbolSize(22)
                }
            }
        }
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
                AxisValueLabel()
            }
        }
    }
}

struct IGRelationshipCard: View {
    let mutual: Int
    let fans: Int
    let notBack: Int
    let onTap: (IGTab) -> Void

    private var total: Int { max(1, mutual + fans + notBack) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Relação").font(.title3.bold())
                Text("Como suas duas listas se cruzam").font(.callout).foregroundStyle(.secondary)
            }
            GeometryReader { g in
                let w = g.size.width - 6
                HStack(spacing: 3) {
                    segment(mutual, IGStyle.mutual, w)
                    segment(fans, IGStyle.fans, w)
                    segment(notBack, IGStyle.notBack, w)
                }
            }
            .frame(height: 14)
            VStack(spacing: 2) {
                IGLegendRow(title: "Mútuos", subtitle: "vocês se seguem", count: mutual, total: total,
                            color: IGStyle.mutual, action: nil)
                IGLegendRow(title: "Você não segue de volta", subtitle: "te seguem", count: fans, total: total,
                            color: IGStyle.fans, action: { onTap(.fans) })
                IGLegendRow(title: "Não te seguem de volta", subtitle: "você segue", count: notBack, total: total,
                            color: IGStyle.notBack, action: { onTap(.notBack) })
            }
            let following = mutual + notBack
            if following > 0 {
                Text("**\(IGFmt.pct(Double(mutual) / Double(following)))** de quem você segue te segue de volta.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .igCard(padding: 20)
    }

    private func segment(_ n: Int, _ c: Color, _ w: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(c.gradient)
            .frame(width: n == 0 ? 0 : max(6, w * CGFloat(n) / CGFloat(total)))
    }
}

struct IGLegendRow: View {
    let title: String
    let subtitle: String
    let count: Int
    let total: Int
    let color: Color
    let action: (() -> Void)?
    @State private var hover = false

    var body: some View {
        Button { action?() } label: {
            HStack(spacing: 10) {
                Circle().fill(color).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.callout.weight(.medium)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(count.formatted()).font(.callout.bold()).monospacedDigit().foregroundStyle(.primary)
                Text(IGFmt.pct(Double(count) / Double(max(1, total))))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
                Image(systemName: "chevron.right").font(.caption2.bold())
                    .foregroundStyle(.tertiary)
                    .opacity(action == nil ? 0 : 1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(hover && action != nil ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .onHover { hover = $0 }
    }
}

// MARK: - Abas

enum IGTab: String, CaseIterable, Identifiable {
    case overview = "Visão geral"
    case lost = "Pararam de seguir"
    case gained = "Novos"
    case notBack = "Não te seguem"
    case fans = "Você não segue"
    case followers = "Seguidores"
    case following = "Seguindo"
    case gone = "Sumiram"
    case history = "Histórico"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "sparkles"
        case .lost: return "person.fill.badge.minus"
        case .gained: return "person.fill.badge.plus"
        case .notBack: return "person.fill.xmark"
        case .fans: return "heart.fill"
        case .followers: return "person.2.fill"
        case .following: return "person.crop.circle.badge.checkmark"
        case .gone: return "person.fill.questionmark"
        case .history: return "clock.fill"
        }
    }
}

struct IGTabBar: View {
    @Binding var tab: IGTab
    let counts: [IGTab: Int]
    let alert: Set<IGTab>
    /// Force Touch numa aba: espiar quem está nela.
    var peek: ((IGTab) -> [String])? = nil
    var onPerson: ((String) -> Void)? = nil
    @State private var peeking: IGTab?
    @Namespace private var ns

    var body: some View {
        IGFlow(spacing: 4) {
            ForEach(IGTab.allCases) { t in pill(t) }
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func pill(_ t: IGTab) -> some View {
        let selected = tab == t
        let isAlert = alert.contains(t)
        let badgeFG: Color = selected ? .white : (isAlert ? IGStyle.lost : .secondary)
        let badgeBG: Color = selected ? .white.opacity(0.25) : (isAlert ? IGStyle.lost.opacity(0.15) : Color.primary.opacity(0.07))
        return Button {
            guard !IGForce.shared.consumeTap() else { return }
            withAnimation(.snappy(duration: 0.25)) { tab = t }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: t.icon).font(.caption.bold())
                Text(t.rawValue).font(.callout.weight(.medium)).lineLimit(1)
                if let n = counts[t] {
                    Text(n.formatted())
                        .font(.caption.bold()).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .foregroundStyle(badgeFG)
                        .background(Capsule().fill(badgeBG))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background {
                if selected {
                    Capsule().fill(IGStyle.gradient).matchedGeometryEffect(id: "tab", in: ns)
                        .shadow(color: IGStyle.magenta.opacity(0.3), radius: 6, y: 2)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .igForce { if peek != nil && t != .overview && t != .history { peeking = t } }
        .popover(isPresented: Binding(get: { peeking == t }, set: { if !$0 { peeking = nil } }), arrowEdge: .bottom) {
            IGListPeek(title: t.rawValue, icon: t.icon, color: IGStyle.magenta, usernames: peek?(t) ?? [],
                       onSelect: { u in peeking = nil; onPerson?(u) },
                       onSeeAll: { peeking = nil; withAnimation(.snappy(duration: 0.25)) { tab = t } })
        }
    }
}

// MARK: - Listas de eventos e contas

struct IGEmptyList: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 36, weight: .semibold)).foregroundStyle(IGStyle.gradient)
            Text(title).font(.headline)
            Text(subtitle).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .igCard()
    }
}

struct IGEventList: View {
    let kind: IGEventKind
    let events: [IGEvent]
    let insights: IGInsights
    let onSelect: (String) -> Void

    var body: some View {
        if events.isEmpty {
            IGEmptyList(
                icon: kind == .lostFollower ? "hand.thumbsup.fill" : "person.badge.clock.fill",
                title: kind == .lostFollower ? "Ninguém parou de te seguir" : "Nenhum seguidor novo",
                subtitle: insights.ordered.count < 2
                    ? "As mudanças aparecem a partir da segunda listagem."
                    : "Nada por aqui entre as listagens que você fez."
            )
        } else {
            let groups = Dictionary(grouping: events, by: \.date).sorted { $0.key > $1.key }
            VStack(alignment: .leading, spacing: 20) {
                ForEach(groups, id: \.key) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(IGFmt.dayLong(group.key)).font(.headline)
                            if let from = group.value.first?.fromDate {
                                Text(IGFmt.range(from, group.key)).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(group.value.count) \(group.value.count == 1 ? "pessoa" : "pessoas")")
                                .font(.callout.bold()).foregroundStyle(IGStyle.color(kind))
                        }
                        VStack(spacing: 0) {
                            ForEach(group.value) { e in
                                IGEventRow(event: e, person: insights.person(e.username), onSelect: onSelect)
                                if e.id != group.value.last?.id { Divider().padding(.leading, 62) }
                            }
                        }
                        .igCard(padding: 6)
                    }
                }
            }
        }
    }
}

struct IGEventRow: View {
    let event: IGEvent
    let person: IGPersonDetail
    let onSelect: (String) -> Void
    @State private var hover = false
    @ObservedObject private var dir = IGProfileDirectory.shared

    var body: some View {
        Button { onSelect(event.username) } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    IGAvatar(username: event.username, size: 40)
                    Image(systemName: event.kind == .lostFollower ? "minus.circle.fill" : (event.kind == .renamed ? "at.circle.fill" : "plus.circle.fill"))
                        .font(.system(size: 15))
                        .foregroundStyle(.white, IGStyle.color(event.kind))
                        .background(Circle().fill(Color.platformControlBackground).padding(1))
                        .offset(x: 3, y: 3)
                        .igTip(event.kind.rawValue, IGExplain.event(event.kind), icon: IGStyle.icon(event.kind), color: IGStyle.color(event.kind))
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        IGNameLabel(username: event.username, font: .body.weight(.semibold), showName: false)
                        if let n = IGProfileDirectory.shared.name(event.username) {
                            Text(n).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                badges
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(hover ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .igPeekable(event.username)
        .overlay(alignment: .trailing) {
            // Saiu mas você ainda segue: botão para deixar de seguir (fora do botão da linha).
            if event.kind == .lostFollower, person.youFollow, !person.followsYou,
               hover || IGActionQueue.shared.status(event.username) != nil {
                IGFollowButton(username: event.username, youFollow: true)
                    .padding(.trailing, 34)
                    .background(Color.platformControlBackground.opacity(0.001))
            }
        }
        .contextMenu {
            igContextMenu(event.username)
            if person.youFollow {
                Divider()
                Button("Deixar de seguir @\(event.username)", role: .destructive) { IGActionQueue.shared.enqueue(event.username, .unfollow) }
            }
        }
    }

    private var subtitle: String {
        let range = IGFmt.range(event.fromDate, event.date)
        switch event.kind {
        case .lostFollower:
            if let s = person.followerSince {
                let label = s.exact ? "Te seguia desde" : "Na sua lista desde"
                return "\(label) \(IGFmt.day(s.date)) (\(IGFmt.duration(from: s.date, to: event.date))) · saiu \(range)"
            }
            return "Saiu \(range)"
        case .gainedFollower:
            return "Começou a te seguir \(range)"
        case .startedFollowing:
            return "Você começou a seguir \(range)"
        case .stoppedFollowing:
            return "Você deixou de seguir \(range)"
        case .renamed:
            return "Antes era @\(event.oldUsername ?? "?") · trocou \(range)"
        }
    }

    @ViewBuilder private var badges: some View {
        if let n = IGProfileDirectory.shared.profile(event.username)?.followerCount {
            Text("\(IGNum.compact(n)) seg.").font(.caption.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
        }
        if event.kind == .lostFollower { IGStatusBadge(username: event.username) }
        switch event.kind {
        case .lostFollower:
            if person.followsYou {
                IGBadge(text: "Voltou a te seguir", color: IGStyle.gained, icon: "arrow.uturn.backward")
            } else if person.youFollow {
                IGBadge(text: "Você ainda segue", color: IGStyle.notBack, icon: "exclamationmark.circle.fill")
            }
        case .gainedFollower:
            if !person.followsYou {
                IGBadge(text: "Já saiu", color: IGStyle.lost)
            } else if !person.followingKnown {
                EmptyView()
            } else if person.youFollow {
                IGBadge(text: "Mútuo", color: IGStyle.mutual, icon: "arrow.left.arrow.right")
            } else {
                IGBadge(text: "Você não segue", color: IGStyle.fans)
            }
        default:
            EmptyView()
        }
    }
}

struct IGAccountList: View {
    let accounts: [IGAccount]
    let sinceLabel: String
    let insights: IGInsights
    let onSelect: (String) -> Void
    /// Mostrar o botão seguir/deixar de seguir sempre (senão só ao passar o mouse).
    var alwaysShowAction = false
    /// Modo seleção (lote): clique marca/desmarca em vez de abrir a ficha.
    var selection: Binding<Set<String>>? = nil

    var body: some View {
        if accounts.isEmpty {
            IGEmptyList(icon: "magnifyingglass", title: "Nenhuma conta", subtitle: "Nada encontrado com esse filtro.")
        } else {
            LazyVStack(spacing: 0) {
                ForEach(accounts, id: \.username) { a in
                    IGAccountRow(account: a, sinceLabel: sinceLabel,
                                 followsYou: insights.currentFollowers.contains(a.username),
                                 youFollow: insights.currentFollowing.contains(a.username),
                                 canAct: insights.latest?.hasBothLists == true,
                                 lastSync: insights.latest?.date,
                                 alwaysShowAction: alwaysShowAction,
                                 selection: selection,
                                 onSelect: onSelect)
                    if a.username != accounts.last?.username { Divider().padding(.leading, 56) }
                }
            }
            .igCard(padding: 6)
        }
    }
}

struct IGAccountRow: View {
    let account: IGAccount
    let sinceLabel: String
    let followsYou: Bool
    let youFollow: Bool
    var canAct = true
    var lastSync: Date? = nil
    var alwaysShowAction = false
    var selection: Binding<Set<String>>? = nil
    let onSelect: (String) -> Void
    @State private var hover = false
    @ObservedObject private var dir = IGProfileDirectory.shared
    @ObservedObject private var actions = IGActionQueue.shared

    private var isSelected: Bool { selection?.wrappedValue.contains(account.username) == true }
    private func toggle() {
        guard let selection else { return }
        if isSelected { selection.wrappedValue.remove(account.username) } else { selection.wrappedValue.insert(account.username) }
    }

    private var mutual: Bool { followsYou && youFollow }
    /// Só oferece ação quando faz sentido: deixar de seguir quem você segue, seguir de volta quem te segue.
    private var showsAction: Bool {
        guard canAct, youFollow || followsYou else { return false }
        return alwaysShowAction || hover || actions.status(account.username) != nil
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { selection != nil ? toggle() : onSelect(account.username) } label: {
                HStack(spacing: 12) {
                    if selection != nil {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? AnyShapeStyle(IGStyle.gradient) : AnyShapeStyle(Color.secondary.opacity(0.5)))
                            .transition(.scale.combined(with: .opacity))
                    }
                    IGAvatar(username: account.username, size: 36)
                    IGNameLabel(username: account.username)
                    if mutual { IGBadge(text: "Mútuo", color: IGStyle.mutual) }
                    IGStatusBadge(username: account.username)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        if let n = dir.profile(account.username)?.followerCount {
                            Text("\(IGNum.compact(n)) seguidores").font(.caption.weight(.semibold)).monospacedDigit()
                        }
                        if let d = account.since {
                            Text("\(sinceLabel) \(IGFmt.day(d))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showsAction && selection == nil {
                IGFollowButton(username: account.username, youFollow: youFollow, since: lastSync)
                    .transition(.opacity)
            }
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10).fill(isSelected ? IGStyle.magenta.opacity(0.08) : Color.primary.opacity(hover ? 0.05 : 0)))
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .igPeekable(account.username)
        .contextMenu {
            igContextMenu(account.username)
            if canAct && youFollow {
                Divider()
                Button("Deixar de seguir @\(account.username)", role: .destructive) { IGActionQueue.shared.enqueue(account.username, .unfollow) }
            } else if canAct && followsYou {
                Divider()
                Button("Seguir @\(account.username) de volta") { IGActionQueue.shared.enqueue(account.username, .follow) }
            }
        }
    }
}

// MARK: - Linha do tempo

struct IGTimeline: View {
    let changes: [IGChange]
    let onSelect: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(changes.enumerated()), id: \.element.id) { i, c in
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 0) {
                        Circle()
                            .fill(c.hasChanges ? AnyShapeStyle(IGStyle.gradient) : AnyShapeStyle(Color.secondary.opacity(0.5)))
                            .frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(Color.platformWindowBackground, lineWidth: 2.5))
                            .padding(.top, 20)
                        Rectangle()
                            .fill(Color.secondary.opacity(i < changes.count - 1 ? 0.22 : 0))
                            .frame(width: 2)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(width: 14)
                    IGTimelineCard(change: c, onSelect: onSelect).padding(.bottom, 14)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct IGTimelineCard: View {
    let change: IGChange
    let onSelect: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(IGFmt.dayLong(change.snapshot.date)).font(.headline)
                Text(IGFmt.relative(change.snapshot.date)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(change.snapshot.scope.summary)
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if change.isBaseline {
                Label("Primeira coleta destas listas: ponto de partida para comparar.", systemImage: "flag.fill")
                    .font(.callout).foregroundStyle(.secondary)
            } else if !change.hasChanges {
                Label("Sem mudanças nas listas comparáveis desta coleta.", systemImage: "checkmark.seal")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                group(.lostFollower, change.lostFollowers)
                group(.gainedFollower, change.gainedFollowers)
                group(.stoppedFollowing, change.stoppedFollowing)
                group(.startedFollowing, change.startedFollowing)
                if !change.renames.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Trocaram de @ · \(change.renames.count)", systemImage: IGStyle.icon(.renamed))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(IGStyle.color(.renamed))
                        IGFlow(spacing: 6) {
                            ForEach(change.renames, id: \.self) { r in
                                HStack(spacing: 4) {
                                    Text("@\(r.from)").font(.caption).strikethrough().foregroundStyle(.secondary)
                                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
                                    IGUserChip(username: r.to, onSelect: onSelect)
                                }
                            }
                        }
                    }
                }
            }
        }
        .igCard(padding: 16)
    }

    @ViewBuilder private func group(_ kind: IGEventKind, _ users: [String]) -> some View {
        if !users.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("\(kind.rawValue) · \(users.count)", systemImage: IGStyle.icon(kind))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(IGStyle.color(kind))
                IGFlow(spacing: 6) {
                    ForEach(users, id: \.self) { IGUserChip(username: $0, onSelect: onSelect) }
                }
            }
        }
    }
}

// MARK: - Ficha da pessoa

struct IGPersonRef: Identifiable { let id: String }

struct IGPersonSheet: View {
    let person: IGPersonDetail
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var dir = IGProfileDirectory.shared
    private var profile: IGProfile? { dir.profile(person.username) }

    var body: some View {
        HStack(spacing: 0) {
            details.frame(width: 420)
            Divider()
            IGProfilePreview(username: person.username)
                .id(person.username)
                .frame(minWidth: 420)
        }
        .frame(width: 940, height: 680)
        .overlay { IGPhotoViewer() }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 26, height: 26)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.1)))
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .igTip("Fechar (Esc)")
            .padding(10)
        }
    }

    @ObservedObject private var fetcher = IGProfileFetcher.shared
    private var loading: Bool { fetcher.current == person.username }
    private var olds: [String] {
        Array(NSOrderedSet(array: person.previousUsernames + (profile?.previousUsernames ?? []))) as? [String] ?? []
    }

    private var details: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    cover
                    identity
                    statsCard.padding(.horizontal, 20).padding(.top, 16)
                    if let bio = profile?.biography?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                        Text(bio).font(.callout)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                            .padding(.horizontal, 28).padding(.top, 14)
                    }
                    if let link = profile?.externalURL, let url = URL(string: link) {
                        Link(destination: url) {
                            Label(url.host(percentEncoded: false)?.replacingOccurrences(of: "www.", with: "") ?? link, systemImage: "link")
                                .font(.callout.weight(.medium)).lineLimit(1)
                        }
                        .foregroundStyle(IGStyle.purple)
                        .padding(.top, 6)
                    }
                    HStack(spacing: 12) {
                        infoTile("Te segue", person.followsYou, known: person.followersKnown, since: person.followsYou ? person.followerSince : nil)
                        infoTile("Você segue", person.youFollow, known: person.followingKnown, since: person.youFollow ? person.followingSince : nil)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    detailsSection.padding(.horizontal, 20).padding(.top, 18)
                    historySection.padding(20)
                }
            }
            footer
        }
        .task(id: person.username) { await IGProfileFetcher.shared.ensure(person.username, details: true) }
    }

    private var cover: some View {
        ZStack(alignment: .topTrailing) {
            IGStyle.gradient
                .overlay(alignment: .topLeading) {
                    Circle().fill(.white.opacity(0.12)).frame(width: 180).offset(x: -60, y: -90)
                }
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(.white.opacity(0.08)).frame(width: 140).offset(x: 40, y: 60)
                }
                .frame(height: 108)
                .clipped()
        }
    }

    private var identity: some View {
        VStack(spacing: 6) {
            // Anel em gradiente, estilo stories.
            IGAvatar(username: person.username, size: 92, hoverCard: false)
                .onTapGesture { IGPeek.shared.showPhoto(person.username) }
                .igForce { IGPeek.shared.showPhoto(person.username) }
                .igTip("Clique ou Force Touch para ver a foto grande")
                .padding(4)
                .background(Circle().fill(Color.platformWindowBackground))
                .padding(3)
                .background(Circle().fill(IGStyle.gradient))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .overlay(alignment: .bottomTrailing) {
                    if loading {
                        ProgressView().controlSize(.small)
                            .padding(5).background(Circle().fill(.regularMaterial))
                    }
                }
                .offset(y: -52)
                .padding(.bottom, -52)
            HStack(spacing: 6) {
                Text("@\(person.username)").font(.title2.bold()).textSelection(.enabled)
                IGAccountMarks(profile: profile, size: 16)
            }
            if let n = profile?.displayName {
                Text(n).font(.headline.weight(.regular)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let cat = profile?.category {
                Text(cat).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            if !olds.isEmpty {
                Label("antes: " + olds.map { "@\($0)" }.joined(separator: ", "), systemImage: "at")
                    .font(.caption).foregroundStyle(.indigo)
            }
            IGFlow(spacing: 6) {
                relationBadge
                IGStatusBadge(username: person.username)
            }
            .fixedSize()
            .padding(.top, 4)
        }
        .padding(.top, 8)
        .padding(.horizontal, 20)
    }

    @ViewBuilder private var statsCard: some View {
        let p = profile
        if p?.followerCount != nil || p?.postCount != nil {
            HStack(spacing: 0) {
                stat(p?.postCount, "posts")
                Divider().frame(height: 30)
                stat(p?.followerCount, "seguidores")
                Divider().frame(height: 30)
                stat(p?.followingCount, "seguindo")
            }
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
        } else if loading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Buscando dados do perfil…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
        }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Detalhes").font(.headline)
            VStack(spacing: 0) {
                if let p = profile {
                    if let priv = p.isPrivate {
                        detailRow(priv ? "lock.fill" : "globe", "Conta", priv ? "Privada" : "Pública")
                    }
                    if p.isBusiness == true { detailRow("briefcase.fill", "Tipo", "Comercial / criador de conteúdo") }
                    if let f = p.followerCount, let g = p.followingCount, g > 0 {
                        detailRow("scalemass", "Proporção", ratioText(f, g))
                    }
                    detailRow("eye", "Nas suas listas desde", IGFmt.dayLong(p.firstSeen))
                    if let c = p.checkedAt { detailRow("arrow.clockwise", "Perfil atualizado", IGFmt.relative(c)) }
                    if let pk = p.pk {
                        detailRow("number", "ID da conta", pk, copy: true)
                    }
                } else {
                    detailRow("questionmark.circle", "Perfil", loading ? "Buscando…" : "Ainda sem dados (vem de um export)")
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ratioText(_ followers: Int, _ following: Int) -> String {
        let r = Double(followers) / Double(following)
        if r >= 1.5 { return "\(String(format: "%.1f", r).replacingOccurrences(of: ".", with: ","))× mais seguidores que seguindo" }
        if r <= 0.67 { return "segue \(String(format: "%.1f", 1 / r).replacingOccurrences(of: ".", with: ","))× mais do que é seguido" }
        return "equilibrada"
    }

    private func detailRow(_ icon: String, _ label: String, _ value: String, copy: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing).textSelection(.enabled).lineLimit(2)
            if copy {
                Button { Platform.copy(value) } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless).help("Copiar")
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Histórico").font(.headline)
            if person.events.isEmpty {
                Text("Nenhuma mudança registrada entre as suas listagens.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(Array(person.events.reversed().enumerated()), id: \.element.id) { i, e in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 0) {
                            Image(systemName: IGStyle.icon(e.kind))
                                .foregroundStyle(IGStyle.color(e.kind))
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(IGStyle.color(e.kind).opacity(0.13)))
                            if i < person.events.count - 1 {
                                Rectangle().fill(Color.secondary.opacity(0.2)).frame(width: 2, height: 14)
                            }
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.kind == .renamed ? "Mudou de @\(e.oldUsername ?? "?") para @\(e.username)" : e.kind.rawValue)
                                .font(.callout.weight(.medium))
                            Text(IGFmt.range(e.fromDate, e.date)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Menu {
                Button("Copiar @\(person.username)") { igCopy(person.username) }
                Button("Copiar link do perfil") { Platform.copy("https://www.instagram.com/\(person.username)/") }
                if let n = profile?.displayName { Button("Copiar nome") { Platform.copy(n) } }
            } label: { Label("Copiar", systemImage: "doc.on.doc") }
                .fixedSize()
            Spacer()
            if person.followingKnown, person.youFollow || person.followsYou {
                IGFollowButton(username: person.username, youFollow: person.youFollow)
            }
            Button { igOpenProfile(person.username) } label: {
                Label("Navegador", systemImage: "safari")
            }
            .buttonStyle(.borderedProminent)
            .tint(IGStyle.magenta)
        }
        .padding(14)
        .background(.bar)
    }

    @ViewBuilder private func stat(_ n: Int?, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(n.map(IGNum.compact) ?? "—").font(.title3.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .help(n.map { "\($0.formatted()) \(label)" } ?? "")
    }

    @ViewBuilder private var relationBadge: some View {
        if !person.followersKnown || !person.followingKnown {
            IGBadge(text: "Relação disponível após importar as duas listas", color: .secondary, icon: "info.circle")
        } else if person.followsYou && person.youFollow {
            IGBadge(text: "Mútuo · vocês se seguem", color: IGStyle.mutual, icon: "arrow.left.arrow.right")
        } else if person.followsYou {
            IGBadge(text: "Te segue · você não segue", color: IGStyle.fans, icon: "heart.fill")
        } else if person.youFollow {
            IGBadge(text: "Não te segue de volta", color: IGStyle.notBack, icon: "person.fill.xmark")
        } else {
            IGBadge(text: "Sem relação atual", color: .secondary)
        }
    }

    private func infoTile(_ title: String, _ yes: Bool, known: Bool, since: IGSince?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Image(systemName: !known ? "questionmark.circle" : (yes ? "checkmark.circle.fill" : "xmark.circle.fill"))
                    .foregroundStyle(!known ? Color.secondary : (yes ? IGStyle.gained : IGStyle.lost))
                Text(!known ? "Não importado" : (yes ? "Sim" : "Não")).font(.title3.bold())
            }
            Group {
                if let since {
                    Text("\(since.exact ? "desde" : "na lista desde") \(IGFmt.day(since.date)) · \(IGFmt.duration(from: since.date))")
                } else {
                    Text(" ")
                }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
    }
}

// MARK: - Estado vazio

struct IGOptionCard: View {
    let icon: String
    let title: String
    let text: String
    let badge: String?
    let prominent: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon).font(.system(size: 26, weight: .semibold))
                    Spacer()
                    if let badge {
                        Text(badge.uppercased()).font(.caption2.bold()).tracking(0.8)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(prominent ? Color.white.opacity(0.25) : IGStyle.magenta.opacity(0.12)))
                    }
                }
                Text(title).font(.title3.bold())
                Text(text).font(.callout).opacity(prominent ? 0.9 : 0.7)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
            .background {
                if prominent {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(IGStyle.gradient)
                } else {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.platformControlBackground)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(prominent ? 0 : 0.08)))
            .shadow(color: prominent ? IGStyle.magenta.opacity(0.3) : .black.opacity(0.06), radius: hover ? 16 : 10, y: hover ? 8 : 4)
            .scaleEffect(hover ? 1.02 : 1)
            .animation(.snappy(duration: 0.2), value: hover)
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
