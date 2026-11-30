import SwiftUI

/// Guia visual de como pedir o export oficial ("Baixar suas informações") do Instagram.
struct IGExportGuide: View {
    let onChooseFile: () -> Void
    let onDirect: () -> Void
    var compact = false
    var embedded = false

    static let dyiURL = URL(string: "https://accountscenter.instagram.com/info_and_permissions/dyi/")!

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !compact { header }
            steps
            if !embedded { dropZone }
            if !compact { tip }
        }
    }

    // MARK: - Cabeçalho

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(IGStyle.gradient)
                Image(systemName: "square.and.arrow.down.on.square.fill")
                    .font(.system(size: 30, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 68, height: 68)
            .shadow(color: IGStyle.magenta.opacity(0.35), radius: 12, y: 6)

            VStack(alignment: .leading, spacing: 4) {
                Text("Exportar do Instagram").font(.title2.bold())
                Text("O jeito oficial e sem risco para a conta: o próprio Instagram gera um arquivo com seus seguidores e quem você segue, incluindo a data em que cada um começou.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button { Platform.open(Self.dyiURL) } label: {
                Label("Abrir no Instagram", systemImage: "arrow.up.right.square")
                    .font(.callout.bold())
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Capsule().fill(IGStyle.gradient))
                    .foregroundStyle(.white)
                    .shadow(color: IGStyle.magenta.opacity(0.3), radius: 6, y: 3)
            }
            .buttonStyle(.plain)
            .help("Abre a página \"Baixar suas informações\" da Central de Contas no navegador")
        }
        .igCard(padding: 22)
    }

    // MARK: - Passos

    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            IGStep(number: 1, icon: "gearshape.fill", title: "Abra \"Baixar suas informações\"",
                   text: "No app ou no site do Instagram, siga este caminho. Ou use o botão \"Abrir no Instagram\" para ir direto.",
                   isLast: false) {
                IGPath(items: ["Configurações", "Central de Contas", "Suas informações e permissões", "Baixar suas informações"])
            }
            IGStep(number: 2, icon: "checklist", title: "Escolha só seguidores e seguindo",
                   text: "Toque em \"Baixar ou transferir informações\", selecione sua conta do Instagram e depois \"Algumas de suas informações\".",
                   isLast: false) {
                HStack(spacing: 8) {
                    IGOptionPill(label: "Conexões", value: "Seguidores e seguindo", icon: "checkmark.square.fill", highlight: true)
                }
            }
            IGStep(number: 3, icon: "slider.horizontal.3", title: "Configure o arquivo",
                   text: "Escolha \"Baixar no dispositivo\" e ajuste as opções assim. O formato precisa ser JSON: em HTML o app não consegue ler.",
                   isLast: false) {
                IGFlow(spacing: 8) {
                    IGOptionPill(label: "Destino", value: "Baixar no dispositivo", icon: "laptopcomputer", highlight: false)
                    IGOptionPill(label: "Período", value: "Desde o início", icon: "calendar", highlight: true)
                    IGOptionPill(label: "Formato", value: "JSON", icon: "curlybraces", highlight: true)
                    IGOptionPill(label: "Qualidade", value: "Qualquer uma", icon: "photo", highlight: false)
                }
            }
            IGStep(number: 4, icon: "envelope.badge.fill", title: "Espere o e-mail do Instagram",
                   text: "O arquivo fica pronto em alguns minutos ou horas. Você recebe um e-mail e uma notificação; baixe o .zip pela mesma página. O link expira em poucos dias.",
                   isLast: false) {
                HStack(spacing: 8) {
                    Image(systemName: "doc.zipper").foregroundStyle(IGStyle.magenta)
                    Text("instagram-seuusuario-AAAA-MM-DD-….zip").font(.callout.monospaced())
                        .lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            IGStep(number: 5, icon: "tray.and.arrow.down.fill", title: "Traga o arquivo para cá",
                   text: embedded
                    ? "Depois de baixar, use \"Já baixei, escolher arquivo\" abaixo ou selecione \"Arquivos\" no modal. Não precisa descompactar: confira a prévia e as opções antes de importar."
                    : "Arraste o .zip para qualquer lugar desta janela ou use o quadro abaixo. Não precisa descompactar. A data da listagem é lida do nome do arquivo.",
                   isLast: true) { EmptyView() }
        }
        .igCard(padding: 22)
    }

    // MARK: - Área de soltar

    private var dropZone: some View {
        Button(action: onChooseFile) {
            VStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(IGStyle.gradient)
                Text("Solte o .zip do Instagram aqui").font(.headline)
                Text("ou clique para escolher o arquivo (também aceita a pasta extraída)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(IGStyle.magenta.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(IGStyle.gradient, style: StrokeStyle(lineWidth: 2, dash: [9, 6])))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Dica

    private var tip: some View {
        HStack(spacing: 14) {
            Image(systemName: "lightbulb.fill")
                .font(.title2).foregroundStyle(.yellow)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.yellow.opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text("Repita de tempos em tempos").font(.headline)
                Text("Cada export vira uma listagem no histórico, e é comparando uma listagem com a anterior que o app descobre quem parou de te seguir. Sem querer esperar o e-mail? Use \"Atualizar agora\".")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button("Atualizar agora", action: onDirect).controlSize(.large)
        }
        .igCard(padding: 18)
    }
}

// MARK: - Peças do guia

private struct IGStep<Extra: View>: View {
    let number: Int
    let icon: String
    let title: String
    let text: String
    let isLast: Bool
    @ViewBuilder let extra: Extra

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(IGStyle.gradient)
                    Text("\(number)").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.white)
                }
                .frame(width: 32, height: 32)
                .shadow(color: IGStyle.magenta.opacity(0.3), radius: 4, y: 2)
                Rectangle()
                    .fill(LinearGradient(colors: [IGStyle.magenta.opacity(0.35), IGStyle.magenta.opacity(0.08)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
                    .opacity(isLast ? 0 : 1)
            }
            .frame(width: 32)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundStyle(IGStyle.magenta)
                    Text(title).font(.headline)
                }
                Text(text).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                extra
            }
            .padding(.top, 5)
            .padding(.bottom, isLast ? 0 : 22)
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Caminho de menus em "migalhas": A › B › C.
private struct IGPath: View {
    let items: [String]

    var body: some View {
        IGFlow(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                HStack(spacing: 6) {
                    Text(item)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(i == items.count - 1 ? IGStyle.magenta.opacity(0.14) : Color.primary.opacity(0.06)))
                        .foregroundStyle(i == items.count - 1 ? IGStyle.magenta : Color.primary)
                    if i < items.count - 1 {
                        Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }
}

/// Uma opção a configurar no Instagram (rótulo + valor certo).
private struct IGOptionPill: View {
    let label: String
    let value: String
    let icon: String
    let highlight: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(highlight ? IGStyle.magenta : .secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(label.uppercased()).font(.caption2.bold()).tracking(0.6).foregroundStyle(.secondary)
                Text(value).font(.callout.weight(.semibold))
            }
            if highlight {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(IGStyle.gained)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(highlight ? IGStyle.magenta.opacity(0.08) : Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(highlight ? IGStyle.magenta.opacity(0.3) : Color.clear))
    }
}
