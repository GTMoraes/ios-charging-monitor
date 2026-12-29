import Charts
import SwiftUI

@main
struct RelogioApp: App {
    init() { Controle.shared.ligar() }

    var body: some Scene {
        WindowGroup { TelaCarga() }
    }
}

/// Uma tela só, de cima para baixo: o que se olha de relance e, rolando, os detalhes.
struct TelaCarga: View {
    @ObservedObject private var c = Controle.shared
    @Environment(\.scenePhase) private var fase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if let r = c.retrato {
                        Topo(r: r, vivo: vivo)
                        aviso
                        if r.naTomada {
                            if r.potencias.count > 2 { Grafico(r: r) }
                            EstaCarga(r: r)
                        } else if !r.ultima.isEmpty {
                            UltimaCarga(r: r)
                        }
                    } else {
                        vazio
                    }
                    Rodape(r: c.retrato, ligacao: c.ligacao)
                }
                .padding(.horizontal, 4)
            }
            // o estado fica na linha do relógio, no alto: não gasta altura
            .navigationTitle(c.retrato.map { Estado($0, vivo: vivo).nome } ?? "ChargeSpeed")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: fase, initial: true) { _, nova in
            switch nova {
            case .active:     c.apareceu()
            case .inactive:   c.pausou()
            case .background: c.saiu()
            @unknown default: break
            }
        }
    }

    /// Os números são de agora? Enquanto o iPhone não responde, os que estão na tela são os de antes.
    private var vivo: Bool {
        if case .ligado = c.ligacao { return true }
        return false
    }

    @ViewBuilder private var aviso: some View {
        if case .falhou(let motivo) = c.ligacao {
            Text(motivo).font(.caption2).foregroundStyle(.orange).multilineTextAlignment(.center)
        }
    }

    private var vazio: some View {
        VStack(spacing: 8) {
            if case .falhou(let motivo) = c.ligacao {
                Image(systemName: "iphone.slash").font(.title2).foregroundStyle(.orange)
                Text(motivo).font(.caption).multilineTextAlignment(.center)
            } else {
                ProgressView()
                Text("Chamando o iPhone").font(.headline).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 110)
    }
}

// MARK: - de relance

/// A % no anel; ao lado, W, V e A; embaixo, a hora prevista, o que chega à bateria e a temperatura.
private struct Topo: View {
    let r: Retrato
    let vivo: Bool

    var body: some View {
        let e = Estado(r, vivo: vivo)
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Anel(r: r, cor: e.cor)
                VStack(alignment: .leading, spacing: 0) {
                    if r.naTomada, let w = r.watts {
                        // um texto só: se faltar largura, encolhe inteiro em vez de cortar com "…"
                        Text("\(Text(Fmt.n(w, 1)).font(.system(size: 26, weight: .bold, design: .rounded)))\u{A0}\(Text("W").font(.system(size: 14, weight: .semibold, design: .rounded)))")
                        if let v = r.volts { Text(Fmt.v(v)).font(.system(size: 17, weight: .medium, design: .rounded)) }
                        if let a = r.amperes { Text(Fmt.a(a)).font(.system(size: 17, weight: .medium, design: .rounded)) }
                        Text(r.onde).font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        Image(systemName: e.icone).font(.system(size: 19)).foregroundStyle(e.cor).padding(.bottom, 3)
                        Text(r.naTomada ? "sem leitura" : "na bateria").font(.system(size: 14))
                        if let t = r.temperatura {
                            Text(Fmt.graus(t)).font(.system(size: 17, weight: .medium, design: .rounded))
                        }
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            if r.naTomada {
                if let p = previsao {
                    Text(p).font(.system(size: 15, weight: .semibold, design: .rounded))
                }
                HStack(spacing: 10) {
                    if r.onde != "na bateria", !r.emEspera, let w = r.naBateria {
                        Text("\(Fmt.w1(w)) na bateria").foregroundStyle(.green)
                    }
                    if let t = r.temperatura { Text(Fmt.graus(t)).foregroundStyle(corDaTemperatura(t)) }
                }
                .font(.system(size: 14, weight: .medium, design: .rounded))
                if r.calor {
                    Label("potência cortada pelo calor", systemImage: "thermometer.high")
                        .font(.caption2).foregroundStyle(.red)
                }
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .opacity(vivo ? 1 : 0.6)
    }

    /// "80% às 22:08, em 34 min".
    private var previsao: String? {
        guard !r.emEspera, let hora = r.previsao else { return nil }
        let falta = hora.timeIntervalSince(.now)
        let base = "\(r.alvo)% às \(Fmt.hora(hora))"
        return vivo && falta > 60 ? base + ", em \(Fmt.duracao(falta))" : base
    }

    private func corDaTemperatura(_ t: Double) -> Color { t >= 40 ? .red : t >= 37 ? .orange : .secondary }
}

private struct Anel: View {
    let r: Retrato
    let cor: Color

    var body: some View {
        ZStack {
            Circle().stroke(cor.opacity(0.25), lineWidth: 8)
            Circle()
                .trim(from: 0, to: min(max(Double(r.nivel ?? 0) / 100, 0), 1))
                .stroke(cor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(r.nivel.map { "\($0)%" } ?? "--")
                .font(.system(size: (r.nivel ?? 0) >= 100 ? 20 : 25, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 90, height: 90)
        .padding(4)
    }
}

// MARK: - detalhes

private struct Grafico: View {
    let r: Retrato

    var body: some View {
        Quadro("Últimos 10 min, W \(r.onde)") {
            Chart(pontos) { p in
                AreaMark(x: .value("Hora", p.hora), y: .value("W", p.w), series: .value("Trecho", p.trecho), stacking: .unstacked)
                    .foregroundStyle(Color.green.opacity(0.25))
                LineMark(x: .value("Hora", p.hora), y: .value("W", p.w), series: .value("Trecho", p.trecho))
                    .foregroundStyle(Color.green)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartXAxis(.hidden)
            .chartXScale(domain: r.em.addingTimeInterval(-600)...r.em.addingTimeInterval(5))
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine()
                    AxisValueLabel {
                        if let x = v.as(Double.self) { Text(Fmt.n(x, 0)).font(.system(size: 10)) }
                    }
                }
            }
            .frame(height: 62)
        }
    }

    private struct Ponto: Identifiable {
        let id: Int
        let hora: Date
        let w: Double
        /// A linha se interrompe onde o iPhone ficou sem medir.
        let trecho: Int
    }

    private var pontos: [Ponto] {
        var trecho = 0
        return r.potencias.indices.map { i in
            if i > 0, r.haS[i - 1] - r.haS[i] > 90 { trecho += 1 }
            return Ponto(id: i, hora: r.em.addingTimeInterval(-r.haS[i]), w: r.potencias[i], trecho: trecho)
        }
    }
}

private struct EstaCarga: View {
    let r: Retrato

    var body: some View {
        Quadro("Esta carga") {
            VStack(spacing: 3) {
                if let i = r.inicio {
                    Linha("Começou", Fmt.quando(i) + (r.nivelInicial.map { ", \($0)%" } ?? ""))
                    Linha("Há", Fmt.duracao(r.em.timeIntervalSince(i)))
                }
                if let e = r.energia { Linha("Entrou", Fmt.wh(e)) }
                if let p = r.pico { Linha("Pico", Fmt.w1(p)) }
                if !r.carregador.isEmpty {
                    Text(r.carregador).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                }
                if !r.perfil.isEmpty {
                    Text(r.perfil).font(.system(size: 13)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct UltimaCarga: View {
    let r: Retrato

    var body: some View {
        Quadro("Última carga" + (r.ultimaEm.map { ", " + Fmt.quando($0) } ?? "")) {
            Text(r.ultima).font(.system(size: 14)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// De quando são os números e a build (é como saber se o app do relógio atualizou).
private struct Rodape: View {
    let r: Retrato?
    let ligacao: Controle.Ligacao

    var body: some View {
        VStack(spacing: 2) {
            TimelineView(.periodic(from: .now, by: 1)) { x in
                Text(legenda(x.date)).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Text("build \(BuildInfo.run) · \(BuildInfo.commit)")
                .font(.system(size: 10).monospaced())
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 2)
    }

    private func legenda(_ agora: Date) -> String {
        guard let r else { return "" }
        let ha = agora.timeIntervalSince(r.em)
        let idade = ha <= 90 ? "há \(max(0, Int(ha))) s"
            : Calendar.current.isDate(r.em, inSameDayAs: agora) ? "números das \(Fmt.hora(r.em))" : "números de \(Fmt.quando(r.em))"
        switch ligacao {
        case .chamando: return "chamando o iPhone…\n" + idade
        case .ligado: return "pelo iPhone · " + idade
        case .falhou: return idade
        }
    }
}

// MARK: - peças

/// Título pequeno e um fundo discreto.
private struct Quadro<Conteudo: View>: View {
    let titulo: String
    let conteudo: Conteudo

    init(_ titulo: String, @ViewBuilder _ conteudo: () -> Conteudo) {
        self.titulo = titulo
        self.conteudo = conteudo()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(titulo).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            conteudo
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct Linha: View {
    let rotulo: String
    let valor: String

    init(_ rotulo: String, _ valor: String) {
        self.rotulo = rotulo
        self.valor = valor
    }

    var body: some View {
        HStack {
            Text(rotulo).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(valor).monospacedDigit()
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// Nome curto, cor e ícone do estado.
private struct Estado {
    let nome: String, cor: Color, icone: String

    init(_ r: Retrato, vivo: Bool) {
        if !r.naTomada {
            (nome, cor, icone) = ("Fora da tomada", (r.nivel ?? 100) <= 20 ? .red : .gray, "bolt.slash.fill")
        } else if r.cheia {
            (nome, cor, icone) = ("Cheia", .green, "checkmark.circle.fill")
        } else if r.emEspera {
            (nome, cor, icone) = ("Em espera", .orange, "pause.circle.fill")
        } else if r.calor {
            (nome, cor, icone) = ("Quente", .red, "thermometer.high")
        } else {
            (nome, cor, icone) = (vivo ? "Carregando" : "ChargeSpeed", .green, "bolt.fill")
        }
    }
}
