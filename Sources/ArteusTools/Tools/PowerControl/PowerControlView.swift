import SwiftUI

struct PowerControlView: View {
    @StateObject private var vm = PowerViewModel()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    presetsBar
                    passwordlessBanner
                    // Lado a lado quando há espaço; empilhado quando a janela é estreita.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            batteryCard
                            acCard
                        }
                        VStack(spacing: 16) {
                            batteryCard
                            acCard
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.vertical, 18)
            }
            footer
        }
        .navigationTitle("Controle de Energia")
        .navigationSubtitle("Comportamento de sono na bateria e no carregador")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    vm.load()
                } label: {
                    Label("Recarregar", systemImage: "arrow.clockwise")
                }
                .disabled(vm.isBusy)
                .help("Reler as configurações atuais do sistema")
            }
        }
        .onAppear { vm.load() }
    }

    private var batteryCard: some View {
        ProfileCard(title: "Na bateria", systemImage: "battery.75",
                    tint: .green, profile: $vm.battery, isAC: false)
    }

    private var acCard: some View {
        ProfileCard(title: "No carregador", systemImage: "powerplug.fill",
                    tint: .blue, profile: $vm.ac, isAC: true)
    }

    private var presetsBar: some View {
        HStack(spacing: 10) {
            Text("Atalhos:").font(.subheadline).foregroundStyle(.secondary)
            Button { vm.applyNeverSleep() } label: { Label("Nunca dormir", systemImage: "moon.zzz") }
            Button { vm.applyAppleDefaults() } label: { Label("Padrão da Apple", systemImage: "apple.logo") }
            Spacer(minLength: 8)
            Text("Toque no ⓘ para entender cada opção")
                .font(.caption).foregroundStyle(.tertiary)
                .lineLimit(1).truncationMode(.tail)
                .layoutPriority(-1)
        }
        .padding(.horizontal, 20)
    }

    private var passwordlessBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: vm.passwordless ? "lock.open.fill" : "lock.fill")
                .foregroundStyle(vm.passwordless ? .green : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(vm.passwordless ? "Aplicando sem senha" : "Pede senha ao aplicar")
                    .font(.subheadline).bold()
                Text(vm.passwordless
                     ? "As alterações são gravadas sem pedir senha de administrador."
                     : "Ative para não precisar digitar a senha toda vez que aplicar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                vm.togglePasswordless()
            } label: {
                Text(vm.passwordless ? "Voltar a pedir senha" : "Dispensar senha…")
            }
            .disabled(vm.isBusy)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill((vm.passwordless ? Color.green : Color.secondary).opacity(0.10))
        )
        .padding(.horizontal, 20)
    }

    private var footer: some View {
        ToolFooter {
            statusView
            Spacer()
            if vm.hasUnsavedChanges && !vm.isBusy {
                Button("Descartar") { vm.revert() }
            }
            Button {
                vm.apply()
            } label: {
                HStack(spacing: 6) {
                    if vm.isBusy { ProgressView().controlSize(.small) }
                    Text("Aplicar")
                }
                .frame(minWidth: 70)
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(vm.isBusy || !vm.hasUnsavedChanges)
        }
    }

    @ViewBuilder
    private var statusView: some View {
        if !vm.statusMessage.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: vm.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(vm.isError ? .red : .green)
                Text(vm.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(vm.isError ? .red : .secondary)
                    .lineLimit(2)
            }
        }
    }
}

// MARK: - Cartão de um perfil

struct ProfileCard: View {
    let title: String
    let systemImage: String
    let tint: Color
    @Binding var profile: PowerProfile
    let isAC: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: systemImage).foregroundStyle(tint)
                Text(title).font(.headline)
                Spacer()
            }
            Text(profile.summary)
                .font(.subheadline).bold()
                .foregroundStyle(profile.sleep == 0 ? tint : .primary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

            SectionHeader("Quando dormir")
            MinutesRow(info: .systemSleep, minutes: $profile.sleep)
            MinutesRow(info: .displaySleep, minutes: $profile.displaySleep)
            MinutesRow(info: .diskSleep, minutes: $profile.diskSleep)

            SectionHeader("Energia e rede")
            ToggleRow(info: .powerNap, isOn: $profile.powerNap)
            ToggleRow(info: .lowPowerMode, isOn: $profile.lowPowerMode)
            ToggleRow(info: .tcpKeepAlive, isOn: $profile.tcpKeepAlive)
            if isAC {
                ToggleRow(info: .wakeOnNetwork, isOn: $profile.wakeOnNetwork)
            } else {
                ToggleRow(info: .reduceBrightness, isOn: $profile.reduceBrightness)
            }
            ToggleRow(info: .ttysKeepAwake, isOn: $profile.ttysKeepAwake)

            SectionHeader("Hibernação (avançado)")
            ToggleRow(info: .standby, isOn: $profile.standby)
            HibernateRow(mode: $profile.hibernateMode)

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(minWidth: 300, maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.25), lineWidth: 1))
    }
}

// MARK: - Linhas de controle

struct MinutesRow: View {
    let info: SettingInfo
    @Binding var minutes: Int
    private let options = [0, 1, 2, 5, 10, 15, 30, 60, 120, 180]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(info.title).font(.subheadline)
                InfoButton(info: info)
                Spacer()
                Text(minutes == 0 ? "Nunca" : "\(minutes) min")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(minutes == 0 ? .green : .primary)
            }
            Picker(info.title, selection: $minutes) {
                ForEach(options, id: \.self) { value in
                    Text(value == 0 ? "Nunca" : "\(value)").tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }
}

struct ToggleRow: View {
    let info: SettingInfo
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(info.title).font(.subheadline)
            InfoButton(info: info)
            Spacer()
            Toggle("", isOn: $isOn).labelsHidden()
        }
    }
}

struct HibernateRow: View {
    @Binding var mode: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(SettingInfo.hibernate.title).font(.subheadline)
                InfoButton(info: .hibernate)
                Spacer()
            }
            Picker("", selection: $mode) {
                Text("Só na RAM").tag(0)
                Text("Sono seguro").tag(3)
                Text("Completa").tag(25)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }
}

// MARK: - Textos de ajuda das configurações

extension SettingInfo {
    static let systemSleep = SettingInfo(
        title: "Dormir do sistema",
        description: "Tempo de inatividade até o Mac entrar em suspensão total, consumindo pouquíssima energia. \"Nunca\" mantém o Mac sempre ligado (útil para servidores, downloads longos ou acesso remoto)."
    )
    static let displaySleep = SettingInfo(
        title: "Desligar a tela",
        description: "Tempo até a tela apagar por inatividade. Não suspende o Mac — apenas economiza energia da tela. É o ajuste que mais poupa bateria no dia a dia."
    )
    static let diskSleep = SettingInfo(
        title: "Dormir do disco",
        description: "Tempo até os discos rígidos pararem de girar por inatividade. Em Macs com SSD tem efeito praticamente nulo."
    )
    static let powerNap = SettingInfo(
        title: "Power Nap",
        description: "Permite que o Mac verifique e-mail, Calendário, Fotos e atualizações do iCloud mesmo dormindo, acordando brevemente de tempos em tempos."
    )
    static let lowPowerMode = SettingInfo(
        title: "Modo de baixo consumo",
        description: "Reduz o desempenho e algumas atividades em segundo plano para estender a bateria. É o mesmo \"Modo de baixo consumo\" dos Ajustes do Sistema."
    )
    static let tcpKeepAlive = SettingInfo(
        title: "Manter conexão TCP ativa",
        description: "Mantém conexões de rede vivas durante o sono, para que \"Buscar\", mensagens e notificações continuem chegando. Desligar economiza mais energia, mas reduz esses serviços."
    )
    static let wakeOnNetwork = SettingInfo(
        title: "Acordar para acesso à rede",
        description: "Acorda o Mac ao receber pacotes de rede (Wake on LAN, compartilhamento de arquivos/tela). Muito útil em desktops e acesso remoto. Só funciona ligado na tomada."
    )
    static let reduceBrightness = SettingInfo(
        title: "Reduzir brilho na bateria",
        description: "Diminui automaticamente o brilho da tela quando o Mac passa a funcionar na bateria, economizando energia."
    )
    static let ttysKeepAwake = SettingInfo(
        title: "Manter acordado em sessão remota",
        description: "Impede o Mac de dormir enquanto houver uma sessão de terminal/SSH remota ativa. Evita perder a conexão durante trabalhos longos."
    )
    static let standby = SettingInfo(
        title: "Standby (hibernação por tempo)",
        description: "Depois de dormir por um longo período, o Mac grava a memória no disco e desliga quase tudo para gastar o mínimo de energia. Acorda um pouco mais devagar em troca de economia."
    )
    static let hibernate = SettingInfo(
        title: "Modo de hibernação",
        description: "Define como o Mac guarda a memória ao dormir:\n\n• Só na RAM — acorda instantâneo, mas perde o estado se acabar a energia.\n• Sono seguro (padrão) — mantém na RAM e copia para o disco por segurança.\n• Hibernação completa — desliga a RAM e usa o disco; acorda mais devagar, ideal para máxima economia."
    )
}
