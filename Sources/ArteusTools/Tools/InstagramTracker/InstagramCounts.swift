import Foundation
import SwiftUI

/// Seguidores / seguindo / posts de todas as contas, lidos como uma prévia de link
/// (sem login, sem cookies, sem a sua sessão — não fica associado à sua conta).
/// Também completa nome e foto de quem veio sem dados (exports).
///
/// Agenda contínua, bem tranquila (isso muda devagar):
/// - cada conta tem a própria data de renovação: 30 dias após a última leitura, com um
///   desvio fixo de ±4 dias por conta (as datas se espalham e não vencem todas juntas);
/// - uma conta por vez, a cada 20–40 s, só enquanto houver conta vencida ou nunca lida;
/// - ordem: quem está na tela → nunca lidas → vencidas há mais tempo;
/// - sem nada vencido, dorme até a próxima data;
/// - a agenda vem de `countsAt` de cada perfil (salvo em profiles.json): sobrevive a fechar o app.
/// Se várias leituras seguidas falharem (Instagram limitando o IP), espera 15 → 30 → 60 min.
@MainActor
final class IGCountsWorker: ObservableObject {
    static let shared = IGCountsWorker()

    enum State: Equatable { case idle(next: Date?), running, waiting(Date), paused, backoff(Date) }

    @Published private(set) var state: State = .idle(next: nil)
    @Published private(set) var current: String?
    @Published private(set) var fresh = 0      // lidas e dentro do prazo
    @Published private(set) var never = 0      // nunca lidas
    @Published private(set) var total = 0

    static let interval: TimeInterval = 30 * 86_400
    static let spread: TimeInterval = 4 * 86_400
    private let gap: ClosedRange<Double> = 20...40
    private let visibleGap: ClosedRange<Double> = 3...6

    private var targets: [String] = []
    private var priority: [String] = []
    private var loop: Task<Void, Never>?
    private var loopID = 0
    private var failures = 0
    private var backoffs = 0
    private var lastFetchAt: Date?

    var isPaused: Bool {
        get { UserDefaults.standard.bool(forKey: "igCountsPaused") }
        set {
            UserDefaults.standard.set(newValue, forKey: "igCountsPaused")
            objectWillChange.send()
            if newValue { stop(); state = .paused } else { restart() }
        }
    }

    // MARK: - Agenda

    /// Desvio fixo por conta (mesmo @ → mesmo desvio), para espalhar as datas.
    private static func jitter(_ u: String) -> TimeInterval {
        var h: UInt64 = 1469598103934665603
        for b in u.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let unit = Double(h % 10_000) / 10_000 // 0..1
        return (unit * 2 - 1) * spread
    }

    /// Quando a conta vence (nil = nunca lida → já).
    func due(_ u: String) -> Date? {
        guard let p = IGProfileDirectory.shared.profile(u) else { return nil }
        guard let c = p.countsAt else { return nil }
        return c.addingTimeInterval(Self.interval + Self.jitter(u))
    }

    private func skip(_ u: String) -> Bool {
        guard let p = IGProfileDirectory.shared.profile(u) else { return false }
        return p.unavailable == true || p.renamedTo != nil
    }

    func needs(_ u: String) -> Bool {
        if skip(u) { return false }
        guard let d = due(u) else { return true }
        return d <= Date()
    }

    /// Próxima conta: visível → nunca lida (na ordem de importância) → vencida há mais tempo.
    private func next() -> (String, visible: Bool)? {
        while let u = priority.popLast() { if needs(u) { return (u, true) } }
        if let u = targets.first(where: { !skip($0) && due($0) == nil }) { return (u, false) }
        let now = Date()
        let overdue = targets.compactMap { u -> (String, Date)? in
            guard !skip(u), let d = due(u), d <= now else { return nil }
            return (u, d)
        }
        return overdue.min { $0.1 < $1.1 }.map { ($0.0, false) }
    }

    private var nextDueDate: Date? {
        targets.compactMap { skip($0) ? nil : due($0) }.min()
    }

    private func recount() {
        total = targets.count
        never = targets.filter { !skip($0) && due($0) == nil }.count
        fresh = targets.filter { u in due(u).map { $0 > Date() } ?? false }.count
    }

    // MARK: - Controle

    /// Contas a manter em dia, em ordem de importância.
    func setTargets(_ usernames: [String]) {
        targets = usernames
        recount()
        restart()
    }

    /// Apareceu na tela: vai para a frente.
    func prioritize(_ u: String) {
        guard needs(u) else { return }
        priority.removeAll { $0 == u }
        priority.append(u)
        if case .idle = state { restart() }
        if case .waiting = state { restart() } // acorda para atender a tela
    }

    private func stop() {
        loop?.cancel(); loop = nil; current = nil
    }

    private func restart() {
        guard !isPaused else { state = .paused; return }
        if case .backoff = state, loop != nil { return }
        stop()
        loopID += 1
        let id = loopID
        loop = Task { [weak self] in
            await self?.run()
            if self?.loopID == id { self?.loop = nil }
        }
    }

    private func run() async {
        while !Task.isCancelled {
            guard let (u, visible) = next() else {
                // Nada vencido: dorme até a próxima data (acorda no máximo a cada 1 h para reavaliar).
                current = nil
                recount()
                let nd = nextDueDate
                state = .idle(next: nd)
                let wait = min(3600, max(60, nd?.timeIntervalSinceNow ?? 3600))
                try? await Task.sleep(for: .seconds(wait))
                continue
            }

            // Ritmo: tranquilo no fundo, mais ágil para quem está na tela.
            if let last = lastFetchAt {
                let remaining = Double.random(in: visible ? visibleGap : gap) - Date().timeIntervalSince(last)
                if remaining > 0 {
                    state = .waiting(Date().addingTimeInterval(remaining))
                    try? await Task.sleep(for: .seconds(remaining))
                    if Task.isCancelled { return }
                }
            }

            state = .running
            current = u
            let result = await IGAnonymousProfile.fetch(u)
            if Task.isCancelled { return }
            lastFetchAt = Date()
            switch result {
            case .exists(let p):
                IGProfileDirectory.shared.upsert(p) // countsAt = agora → re-enfileira para ~30 dias
                failures = 0; backoffs = 0
            case .missing:
                // Não existe para visitantes: a busca com a sua sessão decide (bloqueio x sumiu).
                var p = IGProfileDirectory.shared.profile(u) ?? IGProfile(username: u, firstSeen: Date(), lastSeen: Date())
                p.countsAt = Date()
                IGProfileDirectory.shared.upsert(p)
                failures = 0
            case .unknown(let why):
                failures += 1
                IGDirectDownloader.log("CONTAGEM @\(u) → falhou (\(why))")
                if failures >= 5 {
                    backoffs += 1
                    let minutes = min(60, 15 * pow(2, Double(backoffs - 1)))
                    let until = Date().addingTimeInterval(minutes * 60)
                    state = .backoff(until)
                    current = nil
                    IGDirectDownloader.log("CONTAGEM: muitas falhas seguidas, esperando \(Int(minutes)) min")
                    try? await Task.sleep(for: .seconds(minutes * 60))
                    if Task.isCancelled { return }
                    failures = 0
                }
            }
            current = nil
            recount()
        }
    }
}

/// Linha na central de segundo plano.
struct IGCountsRow: View {
    @ObservedObject private var w = IGCountsWorker.shared

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.3.sequence").frame(width: 16).foregroundStyle(.secondary)
            Text("Seguidores das contas").font(.callout)
            Spacer()
            if case .running = w.state { ProgressView().controlSize(.mini) }
            Text(text).font(.caption.weight(.medium)).monospacedDigit().lineLimit(1)
            Button { w.isPaused.toggle() } label: { Image(systemName: w.isPaused ? "play.fill" : "pause.fill") }
                .buttonStyle(.borderless)
                .igTip(w.isPaused ? "Retomar a leitura de contagens" : "Pausar a leitura de contagens")
        }
        .igTip("Uma conta por vez, a cada 20–40 s, lida como prévia de link (sem login, sem a sua sessão). Cada conta é renovada ~30 dias depois, em datas espalhadas.")
    }

    private var text: String {
        let base = "\(w.fresh.formatted()) de \(w.total.formatted())"
        switch w.state {
        case .backoff(let d): return "esperando · volta \(IGFmt.relative(d))"
        case .paused: return "pausado · \(base)"
        case .running: return "\(base) · lendo @\(w.current ?? "")"
        case .waiting(let d): return "\(base) · próxima \(d.formatted(.dateTime.hour().minute().second()))"
        case .idle(let next):
            if w.never > 0 { return base }
            return next.map { "em dia · próxima \(IGFmt.day($0))" } ?? "em dia"
        }
    }
}
