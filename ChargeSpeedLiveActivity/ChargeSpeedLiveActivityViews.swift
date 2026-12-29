import ActivityKit
import SwiftUI
import WidgetKit

struct ChargeSpeedLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChargeActivityAttributes.self) { context in
            Conteudo(context: context)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                // As regiões laterais encostam na curvatura da ilha: sem margem,
                // o primeiro e o último caractere saem cortados. Daí o padding.
                DynamicIslandExpandedRegion(.leading) {
                    if context.state.detailed {
                        ValueBlock(title: context.state.isWireless ? "na bobina" : "na tomada",
                                   value: Fmt.w(context.state.watts),
                                   alignment: .leading)
                            .padding(.leading, 10)
                    } else {
                        LeanValue(text: Fmt.w(context.state.watts),
                                  tint: StatusIcon.color(context.state))
                            .padding(.leading, 10)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.detailed {
                        ValueBlock(title: "na bateria",
                                   value: Fmt.w(context.state.intoBatteryWatts),
                                   alignment: .trailing)
                            .padding(.trailing, 10)
                    } else {
                        LeanValue(text: Fmt.w(context.state.intoBatteryWatts),
                                  tint: .secondary)
                            .padding(.trailing, 10)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    if context.state.detailed {
                        CenterETA(state: context.state)
                    } else {
                        LeanCenter(state: context.state)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    // No modo enxuto o rodapé some inteiro: é ele que fazia a
                    // ilha virar um card de três alturas.
                    if context.state.detailed {
                        BottomDetail(state: context.state)
                    }
                }
            } compactLeading: {
                HStack(spacing: 2) {
                    Image(systemName: StatusIcon.name(context.state))
                    Text(Fmt.wCurto(context.state.watts))
                        .monospacedDigit()
                }
                .foregroundStyle(context.isStale ? .secondary : StatusIcon.color(context.state))
            } compactTrailing: {
                CompactTrailing(state: context.state)
            } minimal: {
                Image(systemName: StatusIcon.name(context.state))
                    .foregroundStyle(StatusIcon.color(context.state))
            }
            .keylineTint(StatusIcon.color(context.state))
        }
        // sem isto, o relógio mostra só as duas pontas da ilha (potência e hora prevista)
        .supplementalActivityFamilies([.small])
    }
}

/// O iPhone usa o cartão inteiro; o Smart Stack do relógio (e o CarPlay), o pequeno.
private struct Conteudo: View {
    @Environment(\.activityFamily) private var familia
    let context: ActivityViewContext<ChargeActivityAttributes>
    var body: some View {
        if familia == .small { CartaoRelogio(context: context) } else { LockScreenCard(context: context) }
    }
}

// MARK: - Pedaços

/// Lado direito compacto: a previsão, no mesmo espírito do "chega às 20:06".
/// O `style: .time` é desenhado pelo próprio iOS: não depende de atualização nossa.
private struct CompactTrailing: View {
    let state: ChargeActivityAttributes.ContentState
    var body: some View {
        if state.showsETA, let eta = state.eta {
            Text(eta, style: .time)
                .monospacedDigit()
                .foregroundStyle(.green)
        } else {
            Text("\(state.percent)%")
                .monospacedDigit()
                .foregroundStyle(state.onHold ? .orange : .green)
        }
    }
}

/// Um número e mais nada: uma linha de altura, sem legenda embaixo.
private struct LeanValue: View {
    let text: String
    var tint: Color = .primary
    var body: some View {
        Text(text)
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: true, vertical: false)
    }
}

/// Centro do modo enxuto: o nível alinhado com as potências dos lados, e a
/// temperatura logo abaixo em letra miúda, ocupando o vão estreito do centro
/// em vez de uma terceira faixa na largura toda.
private struct LeanCenter: View {
    let state: ChargeActivityAttributes.ContentState
    var body: some View {
        VStack(spacing: -1) {
            Text("\(state.percent)%")
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .monospacedDigit()
            if let t = state.batteryTempC {
                Text(Fmt.n(t, 1) + "°")
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(state.throttling ? .orange : .secondary)
            } else if state.onHold {
                Text("em espera").font(.system(size: 10)).foregroundStyle(.orange)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

private struct CenterETA: View {
    let state: ChargeActivityAttributes.ContentState
    var body: some View {
        VStack(spacing: 0) {
            if state.onHold {
                Text("\(state.percent)%").font(.headline).monospacedDigit()
                Text("em espera").font(.caption2).foregroundStyle(.orange)
            } else if let eta = state.eta, let range = state.etaRange {
                // A hora prevista é o número principal, igual ao "chega às 20:06".
                Text(eta, style: .time)
                    .font(.headline)
                    .monospacedDigit()
                // A contagem desce sozinha, sem nenhuma atualização nossa.
                HStack(spacing: 3) {
                    Text("faltam")
                    Text(timerInterval: range, countsDown: true).monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            } else {
                Text("\(state.percent)%").font(.headline).monospacedDigit()
                Text("carregando").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }
}

/// Rodapé da ilha expandida, só na apresentação completa: barra de progresso,
/// adaptador, perfil PD, temperatura e pico.
private struct BottomDetail: View {
    let state: ChargeActivityAttributes.ContentState

    var body: some View {
        VStack(spacing: 5) {
            ProgressView(value: Double(min(state.percent, state.targetPercent)), total: Double(state.targetPercent))
                .tint(state.onHold ? .orange : .green)

            HStack(spacing: 6) {
                Label(state.adapterName, systemImage: state.isWireless ? "wave.3.right" : "cable.connector")
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !state.negotiated.isEmpty { Text(state.negotiated).lineLimit(1) }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            ThermalLine(state: state)
        }
    }
}

/// Temperatura em destaque: é ela que decide quanta potência o iOS deixa passar,
/// especialmente no sem fio dentro do bolso.
private struct ThermalLine: View {
    let state: ChargeActivityAttributes.ContentState
    var body: some View {
        HStack(spacing: 6) {
            if let t = state.batteryTempC {
                Label(Fmt.graus(t), systemImage: "thermometer.medium")
                    .foregroundStyle(StatusIcon.temperatura(t))
            }
            if let peak = state.peakWatts {
                Label(Fmt.w(peak), systemImage: "arrow.up.right")
                    .foregroundStyle(.secondary)
            }
            if state.throttling {
                Label("potência cortada", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .lineLimit(1)
    }
}

// MARK: - Tela de bloqueio

private struct LockScreenCard: View {
    let context: ActivityViewContext<ChargeActivityAttributes>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: StatusIcon.name(context.state))
                    .foregroundStyle(StatusIcon.color(context.state))
                Text(Fmt.w(context.state.watts))
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(context.isStale ? .secondary : .primary)
                // parou de receber leitura: diz de quando é o número, em vez de parecer vivo
                Text(context.isStale ? "às \(Fmt.hora(context.state.measuredAt))" : context.state.wattsLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    if context.state.showsETA, let eta = context.state.eta {
                        Text(eta, style: .time)
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                        Text("até \(context.state.targetPercent)%")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(context.state.percent)%")
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                        Text(context.state.onHold ? "em espera" : "carregando")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 14) {
                ValueBlock(title: "na bateria",
                           value: Fmt.w(context.state.intoBatteryWatts),
                           alignment: .leading)
                if let v = context.state.inputVoltage {
                    ValueBlock(title: "entrada",
                               value: Fmt.v(v),
                               alignment: .leading)
                }
                if let a = context.state.inputCurrent, !context.state.isWireless {
                    ValueBlock(title: "corrente",
                               value: Fmt.a(a),
                               alignment: .leading)
                }
                Spacer(minLength: 0)
            }

            LockScreenFooter(context: context)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}

/// Rodapé do cartão da tela de bloqueio: adaptador, temperatura e pico numa linha
/// só, e o perfil PD na outra ponta.
private struct LockScreenFooter: View {
    let context: ActivityViewContext<ChargeActivityAttributes>

    var body: some View {
        VStack(spacing: 7) {
            ProgressView(value: Double(min(context.state.percent, context.state.targetPercent)),
                         total: Double(context.state.targetPercent))
                .tint(context.state.onHold ? .orange : .green)

            HStack(spacing: 8) {
                Label(context.state.adapterName,
                      systemImage: context.state.isWireless ? "wave.3.right" : "cable.connector")

                if let t = context.state.batteryTempC {
                    Text("·").foregroundStyle(.tertiary)
                    Label(Fmt.graus(t), systemImage: "thermometer.medium")
                        .foregroundStyle(StatusIcon.temperatura(t))
                }

                if let peak = context.state.peakWatts, peak > 0 {
                    Text("·").foregroundStyle(.tertiary)
                    Label(Fmt.w(peak), systemImage: "arrow.up.right")
                }

                if context.state.throttling {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }

                Spacer(minLength: 6)

                if !context.state.negotiated.isEmpty {
                    Text(context.state.negotiated)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
    }
}

// MARK: - Relógio (Smart Stack)

/// No alto, a % num anel e, ao lado, a potência e V e A. Embaixo, na largura toda, a hora prevista e a temperatura.
/// Cada linha é um texto só, de tamanho fixo: se faltar largura, ela encolhe inteira em vez de cortar com "…".
private struct CartaoRelogio: View {
    let context: ActivityViewContext<ChargeActivityAttributes>

    var body: some View {
        let s = context.state
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                anel(s)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Image(systemName: StatusIcon.name(s)).foregroundStyle(StatusIcon.color(s))
                        Text(s.onHold ? "em espera" : Fmt.w(s.watts)).monospacedDigit()
                    }
                    .font(.system(size: s.onHold ? 15 : 18, weight: .semibold, design: .rounded))
                    Text(entrada(s)).font(.system(size: 13)).monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            Text(rodape(s))
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 8)      // na altura não: ~61 pt de conteúdo já cabem centrados no cartão de 77 a 83 pt
    }

    private func anel(_ s: ChargeActivityAttributes.ContentState) -> some View {
        let cor = StatusIcon.color(s)
        return ZStack {
            Circle().stroke(cor.opacity(0.28), lineWidth: 5)
            Circle()
                .trim(from: 0, to: min(max(Double(s.percent) / 100, 0), 1))
                .stroke(cor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(s.percent)%")
                .font(.system(size: s.percent >= 100 ? 10.5 : 13, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 42, height: 42)
    }

    /// "9,02 V · 1,58 A"; no sem fio não há sensor da corrente que chega na bobina.
    private func entrada(_ s: ChargeActivityAttributes.ContentState) -> String {
        guard let v = s.inputVoltage else { return s.wattsLabel }
        guard !s.isWireless, let a = s.inputCurrent else { return "\(Fmt.n(v, 1))\u{A0}V, sem fio" }
        return "\(Fmt.v(v)) · \(Fmt.a(a))"
    }

    /// "80% às 22:08 · 33,4 °C", ou desde quando não chega leitura.
    private func rodape(_ s: ChargeActivityAttributes.ContentState) -> String {
        if context.isStale { return "sem medir desde \(Fmt.hora(s.measuredAt))" }
        let graus = s.batteryTempC.map(Fmt.graus)
        let hora = s.showsETA ? s.eta.map { "\(s.targetPercent)% às \(Fmt.hora($0))" } : nil
        let texto = [hora, graus].compactMap { $0 }.joined(separator: " · ")
        return texto.isEmpty ? s.adapterName : texto
    }
}

// MARK: - Utilitários

private struct ValueBlock: View {
    let title: String
    let value: String
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(value)
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private enum StatusIcon {
    static func name(_ s: ChargeActivityAttributes.ContentState) -> String {
        if s.onHold { return "pause.circle.fill" }
        if s.throttling { return "thermometer.high" }
        return s.isWireless ? "wave.3.right.circle.fill" : "bolt.fill"
    }
    static func color(_ s: ChargeActivityAttributes.ContentState) -> Color {
        if s.onHold { return .orange }
        if s.throttling { return .red }
        return .green
    }
    static func temperatura(_ t: Double) -> Color {
        if t >= 40 { return .red }
        if t >= 37 { return .orange }
        return .secondary
    }
}
