import SwiftUI
import UniformTypeIdentifiers

struct IGImportPresentation: Identifiable {
    let id = UUID()
    var source: IGImportSource = .api
    var urls: [URL] = []
}

struct IGImportSheet: View {
    @ObservedObject var store: InstagramStore
    let presentation: IGImportPresentation
    @StateObject private var downloader = IGDirectDownloader()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("instagram.import.scope") private var savedScope = IGImportScope.both.rawValue
    @AppStorage("instagram.import.pace") private var savedPace = IGImportPace.standard.rawValue
    @AppStorage("instagram.import.pageSize") private var savedPageSize = 12
    @AppStorage("instagram.import.pauseEvery") private var savedPauseEvery = 10
    @AppStorage("instagram.import.retries") private var savedRetries = 3
    @AppStorage("instagram.import.skipDuplicates") private var savedSkipDuplicates = true
    @State private var source: IGImportSource = .api
    @State private var options = IGImportOptions()
    @State private var urls: [URL] = []
    @State private var preview = IGImportPreview()
    @State private var isPreparing = false
    @State private var isTargeted = false
    @State private var showFilePicker = false
    @State private var showLogin = false
    @State private var loggedIn: Bool?
    @State private var useCustomDate = false
    @State private var customDate = Date()
    @State private var showAdvanced = false
    @State private var showExportGuide = false
    @State private var completedCount: Int?
    @State private var resultErrors: [String] = []
    @State private var estimatedFollowers = ""
    @State private var estimatedFollowing = ""
    @State private var activeEstimate: IGImportEstimate?

    private var busy: Bool { downloader.isRunning || isPreparing || store.isImporting }
    private var estimate: IGImportEstimate? {
        IGImportEstimate(options: options, followers: count(from: estimatedFollowers), following: count(from: estimatedFollowing))
    }
    private var recommendedSource: IGImportSource { estimate?.recommendsAPI == true ? .api : .files }
    private var scopeColor: Color {
        colorScheme == .dark ? Color(red: 0.71, green: 0.55, blue: 1) : IGStyle.purple
    }
    private var canImport: Bool {
        !busy && completedCount == nil && (source == .api ? loggedIn == true : !preview.snapshots.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    sourcePicker.disabled(busy || completedCount != nil)
                    if !busy, completedCount == nil { exportGuide }
                    if Platform.isMac {
                        HStack(alignment: .top, spacing: 20) {
                            configuration.frame(maxWidth: .infinity)
                            summary.frame(width: 230)
                        }
                    } else {
                        configuration
                        summary
                    }
                }
                .padding(24)
            }
            Divider()
            footer
        }
        .background(Color.platformWindowBackground)
        .tint(IGStyle.magenta)
        .macFrame(width: 840, height: 760)
        .interactiveDismissDisabled(busy)
        .background(alignment: .bottomTrailing) {
            HiddenWebView(webView: downloader.webView)
                .frame(width: 2, height: 2).opacity(0.01).allowsHitTesting(false)
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.zip, .folder, .json],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let selected): prepare(selected)
            case .failure(let error): resultErrors = [error.localizedDescription]
            }
        }
        .sheet(isPresented: $showLogin) {
            loginSheet
        }
        .task {
            source = presentation.source
            options.scope = IGImportScope(rawValue: savedScope) ?? .both
            options.pace = IGImportPace(rawValue: savedPace) ?? .standard
            options.pageSize = [12, 24, 48].contains(savedPageSize) ? savedPageSize : 12
            options.longPauseEvery = min(20, max(5, savedPauseEvery))
            options.maxRetries = min(3, max(0, savedRetries))
            options.skipDuplicates = savedSkipDuplicates
            if let latest = store.latest {
                if latest.followersDate != nil { estimatedFollowers = String(latest.followers.count) }
                if latest.followingDate != nil { estimatedFollowing = String(latest.following.count) }
            }
            if !presentation.urls.isEmpty { prepare(presentation.urls) }
            while !Task.isCancelled {
                if !downloader.isRunning {
                    loggedIn = await IGWeb.loggedUserID() != nil
                    if loggedIn == true { showLogin = false }
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
            }
        }
        .onChange(of: options.scope) { _, _ in
            if source == .files, !urls.isEmpty { prepare(urls) }
        }
        .onChange(of: source) { _, value in
            resultErrors = []
            downloader.clearStatus()
            if value == .files, !urls.isEmpty { prepare(urls) }
        }
        .onChange(of: downloader.error) { _, error in
            if error == IGDirectError.sessionExpired.localizedDescription || error == IGDirectError.notLoggedIn.localizedDescription {
                Task { await IGWeb.logout(); loggedIn = false }
            }
        }
        .onDisappear { downloader.cancel() }
    }

    private var titleBar: some View {
        HStack(spacing: 14) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 23, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(IGStyle.gradient, in: RoundedRectangle(cornerRadius: 16))
                .shadow(color: IGStyle.magenta.opacity(0.2), radius: 10, y: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text("Importar do Instagram").font(.title2.bold())
                Text("Sua próxima listagem, do seu jeito.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary).frame(width: 30, height: 30)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain).disabled(busy)
            .accessibilityLabel("Fechar importação")
        }
        .padding(24)
        .background(IGStyle.gradient.opacity(0.055))
    }

    private var sourcePicker: some View {
        let layout = Platform.isMac ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 10))
        return layout {
            ForEach(IGImportSource.allCases) { item in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { source = item }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.icon).font(.title2)
                            .foregroundStyle(source == item ? IGStyle.magenta : .secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(item.title).font(.headline)
                                if recommendedSource == item {
                                    Text("Recomendado").font(.caption2.bold())
                                        .foregroundStyle(IGStyle.gained)
                                }
                            }
                            Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: source == item ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(source == item ? IGStyle.magenta : Color.secondary.opacity(0.4))
                    }
                    .padding(16).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .background(source == item ? IGStyle.magenta.opacity(0.065) : Color.platformControlBackground,
                                in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(source == item ? IGStyle.magenta.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: source == item ? 1.5 : 1))
                    .contentShape(RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(source == item ? [.isSelected] : [])
            }
        }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let completedCount {
                completionCard(completedCount)
            } else if downloader.isRunning {
                progressCard
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    scopePicker
                    if source == .api { connectionCard; estimateCard; apiSettings }
                    else { filesCard }
                    listingSettings
                }
                .disabled(busy)
            }
            messages
        }
    }

    private var exportGuide: some View {
        DisclosureGroup(isExpanded: $showExportGuide) {
            VStack(alignment: .leading, spacing: 14) {
                Button { Platform.open(IGExportGuide.dyiURL) } label: {
                    Label("Abrir no Instagram", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                IGExportGuide(
                    onChooseFile: chooseExportFile,
                    onDirect: { source = .api },
                    compact: true,
                    embedded: true
                )
                Button(action: chooseExportFile) {
                    Label("Já baixei, escolher arquivo", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 16)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "questionmark.circle")
                    .font(.title3).foregroundStyle(IGStyle.magenta)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Como exportar do Instagram").font(.callout.weight(.semibold))
                    Text("Veja como baixar o arquivo com seguidores e seguindo.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .igCard(padding: 16)
    }

    private func chooseExportFile() {
        source = .files
        showFilePicker = true
    }

    private var scopePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("O que importar", number: "01")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                ForEach(IGImportScope.allCases) { scope in
                    Button { options.scope = scope } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Image(systemName: scope.icon).font(.title3)
                                Spacer(minLength: 0)
                                if options.scope == scope {
                                    Image(systemName: "checkmark.circle.fill").font(.caption)
                                }
                            }
                            Text(scope.title).font(.callout.weight(.semibold))
                            Text(scope.detail).font(.caption).foregroundStyle(Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(12).frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
                        .foregroundStyle(options.scope == scope ? scopeColor : Color.primary)
                        .background(options.scope == scope ? scopeColor.opacity(0.075) : Color.primary.opacity(0.025),
                                    in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(options.scope == scope ? scopeColor.opacity(0.6) : .clear, lineWidth: 1.5))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(options.scope == scope ? [.isSelected] : [])
                }
            }
            if options.scope != .both {
                Label("A outra lista mantém a última coleta disponível no histórico.", systemImage: "clock.arrow.circlepath")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .igCard(padding: 16)
    }

    private var connectionCard: some View {
        HStack(spacing: 12) {
            Image(systemName: loggedIn == true ? "checkmark.shield.fill" : "person.crop.circle")
                .font(.title2).foregroundStyle(loggedIn == true ? IGStyle.gained : IGStyle.purple)
                .frame(width: 42, height: 42)
                .background((loggedIn == true ? IGStyle.gained : IGStyle.purple).opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(loggedIn == true ? "Conta conectada" : "Conecte sua conta").font(.callout.bold())
                Text(loggedIn == true ? "Sessão do Instagram disponível." : "Entre pela página do Instagram.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if loggedIn == nil {
                ProgressView().controlSize(.small)
            } else if loggedIn == true {
                Button("Trocar") {
                    Task {
                        await IGWeb.logout()
                        loggedIn = false
                        showLogin = true
                    }
                }
                .buttonStyle(.bordered)
            } else {
                Button("Conectar") { showLogin = true }.buttonStyle(.bordered)
            }
        }
        .igCard(padding: 14)
    }

    private var apiSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Ritmo da importação", number: "02")
            Picker("Ritmo", selection: $options.pace) {
                ForEach(IGImportPace.allCases) { pace in Text(pace.title).tag(pace) }
            }
            .pickerStyle(.segmented)
            Label(options.pace.detail, systemImage: "timer")
                .font(.caption).foregroundStyle(.secondary)
            DisclosureGroup(isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Contas por requisição", selection: $options.pageSize) {
                        Text("12").tag(12)
                        Text("24").tag(24)
                        Text("48").tag(48)
                    }
                    Stepper("Pausa longa a cada \(options.longPauseEvery) requisições", value: $options.longPauseEvery, in: 5...20)
                    Stepper("Novas tentativas: \(options.maxRetries)", value: $options.maxRetries, in: 0...3)
                    Text("Pausas maiores continuam ativas. Se o Instagram pedir para esperar, o app aguarda antes de tentar novamente.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .font(.callout).padding(.top, 12)
            } label: {
                Label("Ajustes avançados", systemImage: "slider.horizontal.3").font(.callout.weight(.medium))
            }
        }
        .igCard(padding: 16)
    }

    private var estimateCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Estimativa de tempo", systemImage: "clock")
                .font(.headline).foregroundStyle(scopeColor)
            Text("Informe as quantidades atuais do seu perfil. Quando disponíveis, preenchemos com os números da última coleta; você pode ajustá-los.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                if options.scope.includesFollowers { estimateInput("Seguidores", text: $estimatedFollowers) }
                if options.scope.includesFollowing { estimateInput("Seguindo", text: $estimatedFollowing) }
            }
            if let estimate {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(estimate.label).font(.title2.bold()).monospacedDigit()
                    Spacer(minLength: 0)
                    Text("~\(estimate.requests.formatted()) requisições")
                        .font(.caption).foregroundStyle(.secondary)
                }
                recommendation(estimate)
            } else {
                Label("Preencha as quantidades das listas selecionadas para calcular.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Inclui páginas e pausas configuradas. A rede e esperas adicionais solicitadas pelo Instagram podem aumentar esse tempo.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .igCard(padding: 16)
    }

    private func estimateInput(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            TextField("Ex.: 1500", text: text).textFieldStyle(.roundedBorder)
                .accessibilityLabel("Quantidade aproximada de \(title.lowercased())")
        }
        .frame(maxWidth: .infinity)
    }

    private func recommendation(_ estimate: IGImportEstimate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(estimate.recommendsAPI ? "API recomendada para esta importação" : "Prefira importar por arquivo",
                  systemImage: estimate.recommendsAPI ? "checkmark.circle.fill" : "doc.zipper")
                .font(.callout.weight(.semibold))
                .foregroundStyle(estimate.recommendsAPI ? IGStyle.gained : IGStyle.notBack)
            Text(estimate.recommendsAPI
                 ? "A faixa estimada fica abaixo de 30 minutos."
                 : "A previsão chega a 30 minutos ou mais. O export do Instagram é mais indicado para esse volume.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !estimate.recommendsAPI {
                Button("Usar arquivos e ver como exportar") {
                    source = .files
                    showExportGuide = true
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func count(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber || $0 == "." || $0 == " " }) else { return nil }
        return Int(trimmed.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: " ", with: ""))
    }

    private var filesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Escolha seus arquivos", number: "02")
            Button { showFilePicker = true } label: {
                VStack(spacing: 8) {
                    Image(systemName: "doc.badge.plus").font(.system(size: 28)).foregroundStyle(IGStyle.magenta)
                    Text(urls.isEmpty ? "Arraste seu export para cá" : "Adicionar ou trocar arquivos")
                        .font(.callout.weight(.semibold))
                    Text("ZIP, pasta extraída ou arquivos JSON").font(.caption).foregroundStyle(.secondary)
                    Text("Escolher arquivos").font(.caption.bold()).foregroundStyle(IGStyle.magenta)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 22)
                .background(IGStyle.magenta.opacity(isTargeted ? 0.1 : 0.025), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(IGStyle.magenta.opacity(isTargeted ? 0.8 : 0.3),
                                                                                     style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .dropDestination(for: URL.self) { selected, _ in
                guard !busy, completedCount == nil, !selected.isEmpty else { return false }
                prepare(selected)
                return true
            } isTargeted: { isTargeted = $0 }
            if isPreparing {
                ProgressView("Lendo e validando os arquivos…").font(.callout).controlSize(.small)
            } else if !urls.isEmpty {
                ForEach(urls, id: \.self) { url in
                    Label(url.lastPathComponent, systemImage: url.pathExtension.lowercased() == "zip" ? "doc.zipper" : "doc.text")
                        .font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                }
            }
            if !preview.snapshots.isEmpty, !isPreparing {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Prévia da importação", systemImage: "checkmark.circle.fill")
                        .font(.callout.bold()).foregroundStyle(IGStyle.gained)
                    ForEach(preview.snapshots) { snapshot in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(snapshot.sourceName).lineLimit(1).truncationMode(.middle)
                                Text("\(snapshot.scope.summary) · \(IGFmt.day(snapshot.date))")
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Text("\(snapshot.followers.count + snapshot.following.count) contas")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }
                .padding(12).background(IGStyle.gained.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            }
            Text("JSONs soltos selecionados juntos formam uma listagem. Cada ZIP ou pasta gera sua própria listagem.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .igCard(padding: 16)
    }

    private var listingSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Organizar a listagem", number: "03")
            VStack(alignment: .leading, spacing: 6) {
                Text("Nome (opcional)").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                TextField("Ex.: acompanhamento de novembro", text: $options.name).textFieldStyle(.roundedBorder)
            }
            if source == .files {
                Toggle("Definir a data da listagem", isOn: $useCustomDate).font(.callout)
                if useCustomDate {
                    DatePicker("Data do export", selection: $customDate, in: ...Date(), displayedComponents: [.date])
                        .font(.callout)
                } else {
                    Text("A data é identificada pelo nome ou pela modificação do arquivo.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle("Ignorar listagens duplicadas", isOn: $options.skipDuplicates).font(.callout)
            Text("Mesmas listas, mesmo tipo de coleta e mesmo dia.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .igCard(padding: 16)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "text.badge.checkmark").foregroundStyle(IGStyle.purple)
                Text("Tudo pronto?").font(.headline)
            }
            Text("Confira sua importação").font(.caption).foregroundStyle(.secondary)
            Divider()
            summaryRow("Origem", value: source == .api ? "API do Instagram" : "Export do Instagram")
            summaryRow("Dados", value: options.scope.summary)
            if source == .api {
                summaryRow("Tempo estimado", value: (downloader.isRunning ? activeEstimate : estimate)?.label ?? "Informe as quantidades")
                summaryRow("Indicação", value: estimate?.recommendsAPI == true ? "API · abaixo de 30 min" : "Prefira arquivos")
                summaryRow("Ritmo", value: options.pace.title)
                summaryRow("Por requisição", value: "\(options.pageSize) contas")
                summaryRow("Data", value: "Agora")
            } else {
                summaryRow("Listagens", value: "\(preview.snapshots.count)")
                summaryRow("Seguidores", value: preview.snapshots.contains(where: \.includesFollowers) ? preview.followers.formatted() : "Não incluídos")
                summaryRow("Seguindo", value: preview.snapshots.contains(where: \.includesFollowing) ? preview.following.formatted() : "Não incluídos")
                summaryRow("Data", value: useCustomDate ? IGFmt.day(customDate) : "Detectar no arquivo")
            }
            summaryRow("Duplicadas", value: options.skipDuplicates ? "Ignorar" : "Permitir")
            Divider()
            Label(source == .api ? "O download percorre todas as páginas das listas selecionadas." : "Os arquivos são validados antes de entrar no histórico.",
                  systemImage: source == .api ? "arrow.down.to.line" : "doc.text.magnifyingglass")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if options.scope != .both {
                Text("Relações como “não te seguem de volta” usam a última coleta de cada lista, quando disponível.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .igCard(padding: 18)
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Importando sua listagem").font(.headline)
                    Text("\(downloader.completedLists) de \(options.scope == .both ? 2 : 1) listas concluídas")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                if options.scope.includesFollowers { counter("Seguidores", count: downloader.downloadedFollowers, color: IGStyle.magenta) }
                if options.scope.includesFollowing { counter("Seguindo", count: downloader.downloadedFollowing, color: IGStyle.purple) }
            }
            Text(downloader.status).font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Status da importação: \(downloader.status)")
            if let startedAt = downloader.startedAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsed = max(0, context.date.timeIntervalSince(startedAt))
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Tempo decorrido: \(Int(elapsed) / 60) min \(Int(elapsed) % 60) s")
                        if let activeEstimate {
                            Text("Restante estimado: \(activeEstimate.remaining(after: elapsed))")
                        }
                    }
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Divider()
            Label("Você pode cancelar a qualquer momento. A listagem só é salva quando todas as listas selecionadas terminam.", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .igCard(padding: 20)
    }

    private func counter(_ title: String, count: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(count.formatted()).font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .foregroundStyle(color).frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private func completionCard(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(IGStyle.gained)
            Text("Importação concluída").font(.title3.bold())
            Text(count == 1 ? "Uma nova listagem foi adicionada ao seu histórico." : "\(count) novas listagens foram adicionadas ao seu histórico.")
                .font(.callout).foregroundStyle(.secondary)
            if source == .api {
                HStack(spacing: 12) {
                    if options.scope.includesFollowers { counter("Seguidores", count: downloader.downloadedFollowers, color: IGStyle.magenta) }
                    if options.scope.includesFollowing { counter("Seguindo", count: downloader.downloadedFollowing, color: IGStyle.purple) }
                }
            }
        }
        .igCard(padding: 20)
    }

    @ViewBuilder private var messages: some View {
        let errors = (source == .files ? preview.errors : []) + resultErrors + (downloader.error.map { [$0] } ?? [])
        if !errors.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(IGStyle.notBack)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if downloader.error != nil {
                    #if os(macOS)
                    Button("Abrir log de diagnóstico") { Platform.open(IGDirectDownloader.logURL) }.linkButtonStyle()
                    #else
                    Button("Compartilhar log de diagnóstico") { Platform.share([IGDirectDownloader.logURL]) }.linkButtonStyle()
                    #endif
                }
            }
            .igCard(padding: 14)
        } else if !downloader.isRunning, !downloader.status.isEmpty, completedCount == nil {
            Label(downloader.status, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        Group {
            if Platform.isMac {
                footerRow
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    footerStatus
                    HStack {
                        Spacer(minLength: 0)
                        footerActions
                    }
                }
            }
        }
        .controlSize(.large).padding(.horizontal, 24).padding(.vertical, 16).background(.bar)
    }

    private var footerRow: some View {
        HStack(spacing: 12) {
            footerStatus
            Spacer(minLength: 0)
            footerActions
        }
    }

    @ViewBuilder private var footerStatus: some View {
            if downloader.isRunning {
                Button("Cancelar importação", role: .cancel) { downloader.cancel() }
            } else {
                Label("Histórico salvo neste dispositivo", systemImage: "internaldrive")
                    .font(.caption).foregroundStyle(.secondary)
            }
    }

    @ViewBuilder private var footerActions: some View {
            if completedCount != nil {
                Button("Concluir") { dismiss() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else {
                Button("Fechar") { dismiss() }.disabled(busy).keyboardShortcut(.cancelAction)
                Button(action: startImport) {
                    Label(source == .api ? "Iniciar importação" : "Importar listagens", systemImage: "arrow.down.to.line")
                }
                .buttonStyle(.borderedProminent).disabled(!canImport).keyboardShortcut(.defaultAction)
            }
    }

    private var loginSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Conectar ao Instagram", systemImage: "lock.shield").font(.headline)
                Spacer()
                Button("Voltar") { showLogin = false }
            }
            .padding(16)
            Divider()
            Text("Entre na página do Instagram. A sessão fica neste dispositivo, como em um navegador.")
                .font(.callout).foregroundStyle(.secondary).padding(12)
            IGLoginWebView()
        }
        .macFrame(width: 520, height: 680)
    }

    private func sectionTitle(_ title: String, number: String) -> some View {
        HStack(spacing: 8) {
            Text(number).font(.caption2.bold().monospacedDigit()).foregroundStyle(IGStyle.magenta)
                .frame(width: 24, height: 24).background(IGStyle.magenta.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
            Text(title).font(.headline)
        }
    }

    private func summaryRow(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium))
        }
    }

    private func prepare(_ selected: [URL]) {
        guard !busy, completedCount == nil, !selected.isEmpty else { return }
        urls = selected
        preview = IGImportPreview()
        resultErrors = []
        isPreparing = true
        let settings = options
        Task {
            preview = await InstagramStore.prepareItems(selected, options: settings)
            isPreparing = false
        }
    }

    private func startImport() {
        guard canImport else { return }
        resultErrors = []
        savedScope = options.scope.rawValue
        savedPace = options.pace.rawValue
        savedPageSize = options.pageSize
        savedPauseEvery = options.longPauseEvery
        savedRetries = options.maxRetries
        savedSkipDuplicates = options.skipDuplicates
        var settings = options
        settings.customDate = source == .files && useCustomDate ? customDate : nil
        if source == .api {
            activeEstimate = estimate
            downloader.start(options: settings) { snapshot in
                let count = store.add(snapshot, skipDuplicates: settings.skipDuplicates)
                resultErrors = store.lastErrors
                if count > 0 { completedCount = count }
            }
        } else {
            let snapshots = preview.snapshots.map { settings.applying(to: $0) }
            let count = store.add(snapshots, skipDuplicates: settings.skipDuplicates)
            resultErrors = store.lastErrors
            if count > 0 { completedCount = count }
        }
    }
}
