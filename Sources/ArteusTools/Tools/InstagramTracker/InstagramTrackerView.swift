import Charts
import SwiftUI
import UniformTypeIdentifiers

struct InstagramTrackerView: View {
    @StateObject private var store = InstagramStore()
    @State private var tab: IGTab = .overview
    @State private var search = ""
    @State private var sort: IGSort = .standard
    @State private var kind: IGKindFilter = .all
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var confirmBatch: (accounts: [String], kind: IGActionQueue.Kind)?
    @ObservedObject private var actions = IGActionQueue.shared
    @State private var isTargeted = false
    @State private var importPresentation: IGImportPresentation?
    @State private var showManager = false
    @State private var person: IGPersonRef?
    @ObservedObject private var profiles = IGProfileDirectory.shared

    var body: some View {
        Group {
            if store.snapshots.isEmpty {
                emptyState
            } else {
                dashboard
            }
        }
        .background(Color.platformWindowBackground)
        .overlay { if isTargeted { dropOverlay } }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, !store.isImporting, importPresentation == nil else { return false }
            importPresentation = IGImportPresentation(source: .files, urls: urls)
            return true
        } isTargeted: { isTargeted = $0 }
        .sheet(isPresented: $showManager) { SnapshotManager(store: store) }
        .sheet(item: $importPresentation) { presentation in
            IGImportSheet(store: store, presentation: presentation)
        }
        .sheet(item: $person) { ref in IGPersonSheet(person: store.insights.person(ref.id)) }
        // WebView invisível da busca de perfis em segundo plano.
        .background(HiddenWebView(webView: IGProfileFetcher.shared.webView)
            .frame(width: 1, height: 1).opacity(0).allowsHitTesting(false).accessibilityHidden(true))
        // WebView da sonda de fotos em alta (abre o perfil de verdade).
        .background(alignment: .topLeading) {
            HiddenWebView(webView: IGPhotoProbe.shared.webView)
                .frame(width: 1100, height: 850).opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)
        }
        // WebView das ações (tamanho de janela real para o site montar os botões).
        .background(alignment: .topLeading) {
            HiddenWebView(webView: IGActionQueue.shared.webView)
                .frame(width: 1100, height: 850).opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)
        }
        .task(id: store.snapshots.count) {
            IGWatcher.shared.update(
                followers: ins.latest?.followersDate != nil ? ins.currentFollowers.count : nil,
                following: ins.latest?.followingDate != nil ? ins.currentFollowing.count : nil,
                date: ins.latest?.date, background: lookupOrder, statusDue: statusDue)
        }
        .overlay { IGPeekOverlay(insights: ins, onOpenSheet: select) }
        .overlay { IGPhotoViewer() }
        .confirmationDialog(
            confirmBatch.map { "\($0.kind == .unfollow ? "Deixar de seguir" : "Seguir") \($0.accounts.count) contas?" } ?? "",
            isPresented: Binding(get: { confirmBatch != nil }, set: { if !$0 { confirmBatch = nil } }),
            presenting: confirmBatch
        ) { b in
            Button(b.kind == .unfollow ? "Deixar de seguir \(b.accounts.count)" : "Seguir \(b.accounts.count)",
                   role: b.kind == .unfollow ? .destructive : nil) {
                actions.enqueue(b.accounts, b.kind)
                withAnimation(.snappy(duration: 0.2)) { selecting = false; selected = [] }
            }
        } message: { b in
            Text(batchMessage(b.accounts.count))
        }
        .onAppear { IGPeek.shared.install(); IGScroll.install() }
        .onDisappear { IGPeek.shared.uninstall() }
        .onChange(of: importPresentation == nil) { _, closed in
            if closed { IGProfileFetcher.shared.retryAfterLogin() }
        }
        .navigationTitle("Seguidores do Instagram")
        .platformSubtitle(subtitle)
        .toolbar { toolbar }
    }

    private var ins: IGInsights { store.insights }

    /// Quem saiu dos seus seguidores (e não voltou): verificar se te bloqueou / sumiu.
    private var statusDue: [String: Date] {
        var d: [String: Date] = [:]
        for e in ins.events(.lostFollower) where !ins.currentFollowers.contains(e.username) {
            d[e.username] = max(d[e.username] ?? .distantPast, e.date)
        }
        return d
    }

    private var goneCount: Int {
        profiles.profiles.values.reduce(0) { $0 + (($1.blockedYou == true || $1.unavailable == true) ? 1 : 0) }
    }

    /// Contas que sumiram: bloquearam você ou foram desativadas/renomeadas.
    private var goneAccounts: (blocked: [IGAccount], missing: [IGAccount]) {
        var known = Set<String>()
        for e in ins.events where e.kind == .lostFollower || e.kind == .stoppedFollowing { known.insert(e.username) }
        known.formUnion(ins.currentFollowers); known.formUnion(ins.currentFollowing)
        var b: [IGAccount] = [], m: [IGAccount] = []
        for u in known.sorted() {
            guard let p = profiles.profile(u) else { continue }
            if p.blockedYou == true { b.append(IGAccount(username: u, since: nil)) }
            else if p.unavailable == true { m.append(IGAccount(username: u, since: nil)) }
        }
        return (b, m)
    }

    /// Ordem da busca de perfis ao fundo: quem saiu primeiro (foco do app), depois o resto.
    private var lookupOrder: [String] {
        var seen = Set<String>(), out: [String] = []
        func add(_ us: [String]) { for u in us where seen.insert(u).inserted { out.append(u) } }
        add(ins.events(.lostFollower).map(\.username))
        add(ins.events(.gainedFollower).map(\.username))
        add(ins.notFollowingBack.map(\.username))
        add(ins.fans.map(\.username))
        add((ins.latest?.followers ?? []).map(\.username))
        add((ins.latest?.following ?? []).map(\.username))
        return out
    }

    private var subtitle: String {
        guard let s = ins.latest else { return "Acompanhe quem entra e quem sai" }
        return "\(ins.ordered.count) \(ins.ordered.count == 1 ? "listagem" : "listagens") · última \(IGFmt.relative(s.date))"
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { importPresentation = IGImportPresentation(source: .api) } label: { Label("Importar", systemImage: "square.and.arrow.down") }
                .help("Configurar uma importação via API ou arquivos")
            Menu {
                Button("Histórico de mudanças…") { saveCSV(store.historyCSV(), name: "historico_instagram.csv") }
                Divider()
                Button("Pararam de te seguir…") {
                    saveCSV(eventsCSV(ins.events(.lostFollower)), name: "pararam_de_seguir.csv")
                }
                if let s = ins.latest {
                    Button("Seguidores…") { saveCSV(store.listCSV(s.followers), name: "seguidores.csv") }
                    Button("Seguindo…") { saveCSV(store.listCSV(s.following), name: "seguindo.csv") }
                    Button("Não te seguem de volta…") { saveCSV(store.listCSV(ins.notFollowingBack), name: "nao_te_seguem_de_volta.csv") }
                    Button("Você não segue de volta…") { saveCSV(store.listCSV(ins.fans), name: "voce_nao_segue_de_volta.csv") }
                }
            } label: { Label("Exportar CSV", systemImage: "tablecells") }
                .disabled(store.snapshots.isEmpty)
                .help("Exportar CSV")
            Button { showManager = true } label: { Label("Listagens", systemImage: "clock.arrow.circlepath") }
                .disabled(store.snapshots.isEmpty)
                .help("Ver, corrigir a data ou remover listagens")
        }
    }

    private func go(_ t: IGTab) {
        search = ""
        kind = .all
        selecting = false
        selected = []
        withAnimation(.snappy(duration: 0.25)) { tab = t }
    }

    private func select(_ username: String) {
        // Clique que fecha um Force Touch não abre a ficha (a prévia já abriu).
        guard !IGForce.shared.consumeTap() else { return }
        person = IGPersonRef(id: username)
    }

    /// Quem está em cada aba (para espiar com Force Touch).
    private func usernames(_ t: IGTab) -> [String] {
        switch t {
        case .lost: return ins.events(.lostFollower).map(\.username)
        case .gained: return ins.events(.gainedFollower).map(\.username)
        case .notBack: return ins.notFollowingBack.map(\.username)
        case .fans: return ins.fans.map(\.username)
        case .followers: return (ins.latest?.followers ?? []).map(\.username)
        case .following: return (ins.latest?.following ?? []).map(\.username)
        case .gone: let g = goneAccounts; return (g.blocked + g.missing).map(\.username)
        case .overview, .history: return []
        }
    }

    // MARK: - Painel

    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                IGChangeBanner { importPresentation = IGImportPresentation(source: .api) }
                statusBanner
                if let s = ins.latest {
                    IGHero(snapshot: s, insights: ins,
                           onRefresh: { importPresentation = IGImportPresentation(source: .api) },
                           onShowLost: { go(.lost) },
                           onShowGained: { go(.gained) })
                }
                IGTabBar(tab: $tab, counts: counts, alert: alertTabs, peek: usernames, onPerson: { u in person = IGPersonRef(id: u) })
                content
            }
            .frame(maxWidth: 1100)
            .padding(Platform.isMac ? 24 : 16)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) { IGStatusBar() }
    }

    private var counts: [IGTab: Int] {
        [
            .lost: ins.events(.lostFollower).count,
            .gained: ins.events(.gainedFollower).count,
            .notBack: ins.notFollowingBack.count,
            .fans: ins.fans.count,
            .followers: ins.currentFollowers.count,
            .following: ins.currentFollowing.count,
            .gone: goneCount,
        ]
    }

    private var alertTabs: Set<IGTab> {
        (ins.latestChange?.lostFollowers.isEmpty == false) ? [.lost] : []
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .overview:
            overview
        case .lost:
            VStack(alignment: .leading, spacing: 16) {
                header("Pararam de te seguir",
                       "Quem saiu, listagem por listagem. \"Você ainda segue\" marca quem saiu mas continua na sua lista de seguindo.")
                IGEventList(kind: .lostFollower, events: filter(ins.events(.lostFollower)), insights: ins, onSelect: select)
            }
        case .gained:
            VStack(alignment: .leading, spacing: 16) {
                header("Novos seguidores", "Quem começou a te seguir, listagem por listagem.")
                IGEventList(kind: .gainedFollower, events: filter(ins.events(.gainedFollower)), insights: ins, onSelect: select)
            }
        case .notBack:
            VStack(alignment: .leading, spacing: 16) {
                header("Não te seguem de volta", "Você segue, mas essas contas não te seguem.")
                if ins.latest?.hasBothLists != true { missingLists }
                else {
                let list = filter(ins.notFollowingBack)
                batchBar(list, .unfollow)
                IGAccountList(accounts: list, sinceLabel: "você segue desde", insights: ins, onSelect: select,
                              alwaysShowAction: true, selection: selecting ? $selected : nil)
                }
            }
        case .fans:
            VStack(alignment: .leading, spacing: 16) {
                header("Você não segue de volta", "Te seguem, mas você não segue essas contas.")
                if ins.latest?.hasBothLists != true { missingLists }
                else {
                let list = filter(ins.fans)
                batchBar(list, .follow)
                IGAccountList(accounts: list, sinceLabel: "te segue desde", insights: ins, onSelect: select,
                              alwaysShowAction: true, selection: selecting ? $selected : nil)
                }
            }
        case .followers:
            VStack(alignment: .leading, spacing: 16) {
                header("Seguidores", "Todas as contas que te seguem na última listagem.")
                if ins.latest?.followersDate == nil { missingLists }
                else { IGAccountList(accounts: filter(ins.latest?.followers ?? []), sinceLabel: "te segue desde", insights: ins, onSelect: select) }
            }
        case .following:
            VStack(alignment: .leading, spacing: 16) {
                header("Seguindo", "Todas as contas que você segue na última listagem.")
                if ins.latest?.followingDate == nil { missingLists }
                else {
                    let list = filter(ins.latest?.following ?? [])
                    batchBar(list, .unfollow)
                    IGAccountList(accounts: list, sinceLabel: "você segue desde", insights: ins, onSelect: select,
                                  selection: selecting ? $selected : nil)
                }
            }
        case .gone:
            let g = goneAccounts
            VStack(alignment: .leading, spacing: 16) {
                header("Sumiram", "Quem saiu e não existe mais para você. Verificado abrindo o perfil com a sua conta e como visitante sem login.")
                Label("Provavelmente te bloquearam · \(g.blocked.count)", systemImage: "hand.raised.fill")
                    .font(.headline).foregroundStyle(IGStyle.lost)
                    .igTip("O perfil aparece para quem não está logado, mas não para a sua conta.")
                if g.blocked.isEmpty {
                    Text("Ninguém por enquanto.").font(.callout).foregroundStyle(.secondary)
                } else {
                    IGAccountList(accounts: filter(g.blocked), sinceLabel: "", insights: ins, onSelect: select)
                }
                Label("Desativadas, apagadas ou trocaram de @ · \(g.missing.count)", systemImage: "person.fill.questionmark")
                    .font(.headline).foregroundStyle(.secondary).padding(.top, 6)
                if g.missing.isEmpty {
                    Text("Ninguém por enquanto.").font(.callout).foregroundStyle(.secondary)
                } else {
                    IGAccountList(accounts: filter(g.missing), sinceLabel: "", insights: ins, onSelect: select)
                }
                Text("A verificação roda em segundo plano para quem saiu dos seus seguidores desde a última listagem.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .history:
            VStack(alignment: .leading, spacing: 16) {
                header("Linha do tempo", "Tudo o que mudou em cada listagem. Clique em alguém para ver a ficha.", searchable: false)
                IGTimeline(changes: ins.changes, onSelect: select)
                Text("Trocas de @ são reconhecidas nas listagens baixadas pelo app (pelo ID da conta). Em exports do Instagram, aparecem como uma saída e uma entrada. Contas desativadas ou que te bloquearam aparecem como saída.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 22) {
            IGSinceLastCard(insights: ins, onSelect: select, onSeeAll: go, onRefresh: { importPresentation = IGImportPresentation(source: .api) })

            let p = ins.previous
            let s = ins.series
            let cards = Group {
                IGMetricCard(title: "Seguidores", value: ins.currentFollowers.count,
                             delta: p.flatMap { $0.followersDate != nil ? ins.currentFollowers.count - $0.followers.count : nil },
                             icon: "person.2.fill", color: IGStyle.followers,
                             series: s.filter(\.hasFollowers).map(\.followers), action: { go(.followers) }, peekUsers: usernames(.followers), onPerson: { u in person = IGPersonRef(id: u) },
                             isAvailable: ins.latest?.followersDate != nil)
                IGMetricCard(title: "Seguindo", value: ins.currentFollowing.count,
                             delta: p.flatMap { $0.followingDate != nil ? ins.currentFollowing.count - $0.following.count : nil },
                             icon: "person.crop.circle.badge.checkmark", color: IGStyle.following,
                             series: s.filter(\.hasFollowing).map(\.following), action: { go(.following) }, peekUsers: usernames(.following), onPerson: { u in person = IGPersonRef(id: u) },
                             isAvailable: ins.latest?.followingDate != nil)
                IGMetricCard(title: "Não te seguem de volta", value: ins.notFollowingBack.count,
                             delta: s.count > 1 && s[s.count - 2].hasBothLists ? s[s.count - 1].notBack - s[s.count - 2].notBack : nil,
                             icon: "person.fill.xmark", color: IGStyle.notBack, positiveIsGood: false,
                             series: s.filter(\.hasBothLists).map(\.notBack), action: { go(.notBack) }, peekUsers: usernames(.notBack), onPerson: { u in person = IGPersonRef(id: u) }, isAvailable: ins.latest?.hasBothLists == true)
                IGMetricCard(title: "Você não segue de volta", value: ins.fans.count,
                             delta: s.count > 1 && s[s.count - 2].hasBothLists ? s[s.count - 1].fans - s[s.count - 2].fans : nil,
                             icon: "heart.fill", color: IGStyle.fans,
                             series: s.filter(\.hasBothLists).map(\.fans), action: { go(.fans) }, peekUsers: usernames(.fans), onPerson: { u in person = IGPersonRef(id: u) }, isAvailable: ins.latest?.hasBothLists == true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { cards.frame(minWidth: 200) }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) { cards }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: Platform.isMac ? 400 : 300), spacing: 14, alignment: .top)], spacing: 14) {
                IGEvolutionCard(series: s)
                if ins.latest?.hasBothLists == true {
                IGRelationshipCard(mutual: ins.mutualCount, fans: ins.fans.count,
                                   notBack: ins.notFollowingBack.count, onTap: go)
                } else { missingLists }
                IGAudienceCard(insights: ins, onSelect: select) { k in
                    go(.followers)
                    kind = k
                }
            }
        }
    }

    // MARK: - Lote

    /// Barra de seleção em lote: marca várias contas e manda para a fila (aos poucos).
    @ViewBuilder private func batchBar(_ accounts: [IGAccount], _ action: IGActionQueue.Kind) -> some View {
        let verb = action == .unfollow ? "Deixar de seguir" : "Seguir de volta"
        // Quem já está na fila ou já foi feito depois da última listagem não entra de novo.
        let eligible = accounts.map(\.username).filter { u in
            switch actions.status(u) {
            case nil, .failed: return true
            default: return false
            }
        }
        if !selecting {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selecting = true }
                } label: {
                    Label("Selecionar em lote", systemImage: "checklist")
                }
                .disabled(eligible.isEmpty)
                .igTip("Marque várias contas e mande para a fila: \(verb.lowercased()) aos poucos, com pausas e limite diário.")
                if !actions.items.isEmpty {
                    Text("\(actions.items.count) na fila").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
        } else {
            HStack(spacing: 10) {
                Text("\(selected.count) selecionada\(selected.count == 1 ? "" : "s")").font(.callout.bold()).monospacedDigit()
                Button("Todas (\(eligible.count))") { selected = Set(eligible) }.buttonStyle(.link)
                    .igTip("Seleciona todas as contas visíveis (respeita busca e filtros)")
                if !selected.isEmpty { Button("Limpar") { selected = [] }.buttonStyle(.link) }
                Spacer()
                Button("Cancelar") { withAnimation(.snappy(duration: 0.2)) { selecting = false; selected = [] } }
                Button {
                    confirmBatch = (Array(selected).sorted(), action)
                } label: {
                    Label("\(verb) \(selected.count)", systemImage: action == .unfollow ? "person.2.slash.fill" : "person.2.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(action == .unfollow ? IGStyle.lost : IGStyle.magenta)
                .disabled(selected.isEmpty)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(IGStyle.magenta.opacity(0.25)))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func batchMessage(_ n: Int) -> String {
        let limit = actions.dailyLimit
        let days = Int(ceil(Double(n) / Double(limit)))
        let span = days <= 1 ? "cerca de \(max(1, Int((Double(n) * 35 / 60).rounded()))) min" : "\(days) dias (até \(limit) por dia)"
        return "Vai aos poucos, uma conta por vez: \(span). A fila fica salva e continua mesmo se você fechar o app. Se o Instagram barrar, ela para sozinha e retoma numa próxima janela."
    }

    private var missingLists: some View {
        IGEmptyList(icon: "tray.and.arrow.down", title: "Falta importar uma lista",
                    subtitle: "Importe seguidores e seguindo para ver todas as relações entre contas.")
    }

    private func header(_ title: String, _ subtitle: String, searchable: Bool = true) -> some View {
        ViewThatFits(in: .horizontal) {
            headerRow(title, subtitle, searchable: searchable)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title2.bold())
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if searchable { HStack { listMenu; searchField } }
            }
        }
    }

    private func headerRow(_ title: String, _ subtitle: String, searchable: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.bold())
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if searchable {
                    Label("Passe o mouse em alguém e aperte Espaço (ou Force Touch) para espiar o perfil", systemImage: "eye")
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            if searchable { listMenu; searchField }
        }
    }

    /// Ordenar e filtrar pelas informações do perfil.
    private var listMenu: some View {
        let active = sort != .standard || kind != .all
        return Menu {
            Picker("Ordenar por", selection: $sort) {
                ForEach(IGSort.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) }
            }
            Picker("Mostrar", selection: $kind) {
                ForEach(IGKindFilter.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) }
            }
            if active {
                Divider()
                Button("Limpar filtros") { sort = .standard; kind = .all }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                if active { Text(kind != .all ? kind.rawValue : sort.rawValue).font(.callout) }
            }
            .foregroundStyle(active ? IGStyle.magenta : .secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Ordenar e filtrar (seguidores, verificadas, privadas…)")
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Buscar @ ou nome", text: $search).textFieldStyle(.plain)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(width: 240)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "@", with: "") }

    private func filter(_ a: [IGAccount]) -> [IGAccount] {
        let found = a.filter { (query.isEmpty || profiles.matches($0.username, query: query)) && kind.accepts(profiles.profile($0.username)) }
        return sort.apply(found, profiles: profiles)
    }

    private func filter(_ e: [IGEvent]) -> [IGEvent] {
        e.filter {
            (query.isEmpty || profiles.matches($0.username, query: query) || ($0.oldUsername?.lowercased().contains(query) ?? false))
                && kind.accepts(profiles.profile($0.username))
        }
    }

    @ViewBuilder private var statusBanner: some View {
        if let snapshot = ins.latest, snapshot.scope != .both {
            VStack(alignment: .leading, spacing: 6) {
                Label("Última importação: \(snapshot.scope.summary.lowercased())", systemImage: "slider.horizontal.3")
                    .font(.callout.weight(.semibold))
                if !snapshot.hasBothLists {
                    Text("A outra lista ainda não foi importada. As relações entre contas aparecem quando as duas estiverem disponíveis.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Seguidores: \(IGFmt.day(snapshot.followersDate!)) · seguindo: \(IGFmt.day(snapshot.followingDate!)). As relações usam a última coleta de cada lista.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .igCard(padding: 14)
        }
        if store.isImporting || store.lastMessage != nil || !store.lastErrors.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if store.isImporting { ProgressView("Importando…").controlSize(.small) }
                if let msg = store.lastMessage {
                    Label(msg, systemImage: "checkmark.circle.fill").foregroundStyle(IGStyle.gained)
                }
                ForEach(store.lastErrors, id: \.self) { e in
                    Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(IGStyle.notBack)
                }
            }
            .font(.callout)
            .igCard(padding: 14)
        }
    }

    // MARK: - Estado vazio

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 30) {
                VStack(spacing: 14) {
                    ZStack {
                        Circle().fill(IGStyle.gradient).frame(width: 100, height: 100)
                            .shadow(color: IGStyle.magenta.opacity(0.35), radius: 18, y: 8)
                        Image(systemName: "person.2.fill").font(.system(size: 42, weight: .semibold)).foregroundStyle(.white)
                    }
                    Text("Acompanhe seus seguidores").font(.largeTitle.bold())
                    Text("Faça uma listagem agora e outras de tempos em tempos. O app mostra quem parou de te seguir, quem chegou e quem não te segue de volta.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 520)
                }
                HStack(spacing: 16) {
                    IGOptionCard(icon: "arrow.down.circle.fill", title: "Baixar do Instagram",
                                 text: "Indicado para imports com estimativa abaixo de 30 minutos. Confira a previsão no modal.",
                                 badge: "Menos de 30 min", prominent: false) { importPresentation = IGImportPresentation(source: .api) }
                    IGOptionCard(icon: "doc.zipper", title: "Importar export",
                                 text: "Arraste aqui o .zip do \"Baixar suas informações\" do Instagram, ou escolha o arquivo.",
                                 badge: "Para imports longos", prominent: true) { importPresentation = IGImportPresentation(source: .files) }
                }
                .frame(maxWidth: 660)
                statusBanner.frame(maxWidth: 660)
            }
            .padding(40)
            .frame(maxWidth: .infinity)
        }
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(IGStyle.gradient, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(IGStyle.magenta.opacity(0.07)))
            .overlay(Label("Solte para configurar a importação", systemImage: "tray.and.arrow.down.fill")
                .font(.title2.bold()).foregroundStyle(IGStyle.magenta))
            .padding(12)
            .allowsHitTesting(false)
    }

    // MARK: - CSV

    private func eventsCSV(_ events: [IGEvent]) -> String {
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withFullDate]
        var rows = ["username,nome,profile_url,detectado_em,listagem_anterior,voce_ainda_segue"]
        for e in events {
            let still = ins.currentFollowing.contains(e.username) ? "sim" : "não"
            rows.append("\(e.username),\(csvField(profiles.name(e.username))),https://www.instagram.com/\(e.username),\(df.string(from: e.date)),\(df.string(from: e.fromDate)),\(still)")
        }
        return rows.joined(separator: "\n") + "\n"
    }

    private func saveCSV(_ text: String, name: String) {
        Platform.saveText("\u{FEFF}" + text, suggestedName: name)
    }
}

private struct SnapshotManager: View {
    @ObservedObject var store: InstagramStore
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: IGSnapshot?
    @State private var cache: (bytes: Int, count: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Listagens").font(.title3.bold())
                Spacer()
                #if os(macOS)
                Button("Abrir pasta de dados") { Platform.open(store.dataFolder) }
                #endif
                Button("Fechar") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "photo.stack").foregroundStyle(.secondary)
                if let cache {
                    Text("Fotos de perfil em cache: \(cache.count) · \(ByteCountFormatter.string(fromByteCount: Int64(cache.bytes), countStyle: .file))")
                } else {
                    Text("Calculando cache de fotos…")
                }
                Text("· uma por pessoa, atualizada quando ela troca de foto").foregroundStyle(.secondary)
                Spacer()
                Button("Limpar fotos") {
                    IGProfileDirectory.shared.clearAvatars()
                    Task { cache = await IGProfileDirectory.shared.avatarCacheSize() }
                }
                .disabled((cache?.count ?? 0) == 0)
            }
            .font(.caption)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .task { cache = await IGProfileDirectory.shared.avatarCacheSize() }
            Divider()
            List {
                ForEach(store.ordered.reversed()) { s in
                    HStack(spacing: 12) {
                        DatePicker("", selection: Binding(
                            get: { s.date },
                            set: { store.updateDate(s, to: $0) }
                        ), displayedComponents: .date)
                        .labelsHidden()
                        .help("Data da listagem (corrija se o nome do arquivo não tinha a data)")
                        VStack(alignment: .leading) {
                            Text(s.sourceName).lineLimit(1).truncationMode(.middle)
                            Text("Importado: \(s.scope.summary)").font(.caption).foregroundStyle(IGStyle.purple)
                            Text("\(s.followers.count) seguidores · \(s.following.count) seguindo · importado em \(s.importedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { pendingDelete = s } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("Remover esta listagem do histórico")
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .macFrame(width: 640, height: 420)
        .confirmationDialog("Remover esta listagem do histórico?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { s in
            Button("Remover", role: .destructive) { store.delete(s) }
        } message: { s in
            Text("\(s.sourceName) será removido. O arquivo original não é apagado.")
        }
    }
}
