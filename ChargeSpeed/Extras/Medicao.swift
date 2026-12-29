import Foundation
import UIKit

/// Quem cuida da medição: quando ler, por quanto tempo seguir lendo e o que fazer com cada leitura.
///
/// Toda leitura passa por `leitura(_:)`, venha de onde vier: da tela do app (1 por segundo), do laço de segundo plano, de um
/// atalho ou do relógio. O build engancha essa chamada no PowerMonitor (`ferramentas/ganchos.py`). É dali que saem o
/// histórico, os avisos, a previsão e a Atividade ao Vivo, e é ali que se decide que o carregador saiu.
@MainActor
final class Medicao {
    static let shared = Medicao()
    private init() {}

    /// O app está na tela: quem chama as leituras é a ContentView.
    private(set) var appAtivo = false
    /// Carregador ligado. Só vira falso depois de três leituras seguidas dizendo que não: uma ruim isolada não encerra nada.
    private(set) var naTomada = false
    /// Carga parada há pelo menos 45 s, com o carregador ligado (limite de carga, carregamento otimizado, calor).
    private(set) var emEspera = false
    private(set) var previsao = Previsao()
    /// Você usou o atalho "Parar monitor" com o carregador ligado: não volta a medir sozinho até desplugar ou abrir o app.
    private(set) var parado = false

    private let monitor = PowerMonitor.shared
    private var laco: Task<Void, Never>?
    /// Número do laço em curso: o que terminou não pode apagar o que começou depois dele.
    private var volta = 0
    private var cortesiaAte = Date.distantPast
    private var semTomada = 0
    private var saiuEm: Date?
    private var paradaDesde: Date?

    // MARK: ligar

    /// No init do App, antes de qualquer tela: acordado em segundo plano, o app roda sem tela nenhuma.
    func ligar() {
        // o iOS avisa na hora quando o carregador entra ou sai: não precisa esperar a próxima leitura do laço
        UIDevice.current.isBatteryMonitoringEnabled = true
        for aviso in [UIDevice.batteryStateDidChangeNotification, UIDevice.batteryLevelDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: aviso, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Medicao.shared.bateriaMudou() }
            }
        }
    }

    // MARK: cada leitura

    func leitura(_ m: PowerMonitor) {
        guard let snap = m.snapshot else { return }
        guard snap.externalConnected else {
            semTomada += 1
            if semTomada == 1 { saiuEm = snap.date }
            if semTomada == 3 { desplugou() }
            return
        }
        if semTomada > 0, naTomada { ChargeHistoryStore.shared.piscou() }
        semTomada = 0
        naTomada = true
        if !parado { KeepAlive.shared.start() }

        // logo depois de plugar a leitura crua diz "em espera" por alguns segundos, antes de a corrente subir
        paradaDesde = snap.isChargingOnHold ? paradaDesde ?? snap.date : nil
        emEspera = paradaDesde.map { snap.date.timeIntervalSince($0) >= 45 } ?? false

        if let nivel = snap.percent {
            previsao.leitura(nivel: nivel, watts: snap.batteryWatts ?? snap.primaryWatts?.value ?? 0, parada: emEspera,
                             alvo: LiveActivityController.targetPercent, bateriaWh: m.batteryWattHours, agora: snap.date)
        }
        let historico = ChargeHistoryStore.shared
        historico.leitura(snap)
        if let carga = historico.openRecord { Avisos.shared.leitura(snap, carga: carga, calor: m.isThermalStateHigh) }
        LiveActivityController.shared.sync(m)
    }

    private func desplugou() {
        // visto agora, a carga termina agora; se aconteceu com o app fechado, termina na última leitura que ela tem
        ChargeHistoryStore.shared.encerrar(em: naTomada ? saiuEm : nil)
        naTomada = false
        parado = false
        emEspera = false
        paradaDesde = nil
        previsao = Previsao()
        pararLaco()
        KeepAlive.shared.stop()
        LiveActivityController.shared.endActivity()
    }

    // MARK: dentro e fora da tela

    func entrouNaTela() {
        appAtivo = true
        parado = false
        pararLaco()
        LiveActivityController.shared.adopt()
        // Com o app em uso o iOS sempre deixa ligar a localização, até com "Ao
        // usar". Religa aqui para o modo contínuo valer quando o app sair da tela.
        if naTomada { KeepAlive.shared.restart() }
    }

    func saiuDaTela() {
        appAtivo = false
        ChargeHistoryStore.shared.flush()
        seguirMedindo()
    }

    /// O iOS deu tempo de execução com o app fora da tela (tarefa agendada, relógio): lê já e, na tomada, segue medindo.
    func acordar(_ como: String) async {
        guard !appAtivo else { return }
        LiveActivityController.shared.adopt()
        monitor.refresh()
        await confirmarSaida()
        continuar(como)
    }

    /// O carregador saiu mesmo? Lê de novo até três vezes seguidas; na terceira, `desplugou` encerra o que estiver aberto,
    /// inclusive a atividade e a carga que ficaram de quando o app foi fechado.
    private func confirmarSaida() async {
        for _ in 0..<3 where semTomada > 0 && semTomada < 3 {
            try? await Task.sleep(for: .milliseconds(300))
            monitor.refresh()
        }
    }

    /// Segue medindo daqui em diante, se o carregador estiver ligado, e anota quem acordou o app.
    func continuar(_ como: String) {
        guard !appAtivo, naTomada else { return }
        if laco == nil { Acordadas.anotar(como) }
        seguirMedindo()
    }

    private func bateriaMudou() {
        guard !appAtivo else { return }
        if laco == nil {
            Task { await acordar("carregador") }
        } else {
            pararLaco()                     // lê já, em vez de esperar até 30 s
            seguirMedindo()
        }
    }

    // MARK: atalhos

    /// Atalho "Iniciar monitor": até quatro leituras, com meio segundo entre elas, até aparecer corrente.
    func aquecer() async -> PowerSnapshot? {
        parado = false
        LiveActivityController.shared.adopt()
        for n in 0..<4 {
            if n > 0 { try? await Task.sleep(for: .milliseconds(500)) }
            monitor.refresh()
            guard let snap = monitor.snapshot else { return nil }
            if !snap.externalConnected || (snap.primaryWatts?.value ?? 0) > 0.5 { break }
        }
        return monitor.snapshot
    }

    /// Atalho "Parar monitor". Devolve se havia o que parar.
    func parar() async -> Bool {
        let atividade = LiveActivityController.shared
        atividade.adopt()
        let havia = atividade.isRunning || laco != nil
        // quase sempre quem chama é a automação "carregador desconectado"
        monitor.refresh()
        await confirmarSaida()
        if naTomada {
            parado = true
            pararLaco()
            KeepAlive.shared.stop()
            ChargeHistoryStore.shared.flush()
        }
        atividade.endActivity()
        return havia
    }

    // MARK: relógio

    /// O relógio perguntou: lê, responde e, na tomada, segue medindo. Se a Atividade ao Vivo estava congelada, volta a andar.
    func paraRelogio() async -> Retrato {
        if appAtivo {
            // com o app aberto há uma leitura por segundo; só falta se ele acabou de abrir
            if Date.now.timeIntervalSince(monitor.snapshot?.date ?? .distantPast) > 3 { monitor.refresh() }
        } else {
            let acabouDeAcordar = laco == nil
            await acordar("relógio")
            // num processo recém-acordado, os sensores levam um instante para responder
            if acabouDeAcordar {
                for _ in 0..<3 where naTomada && monitor.snapshot?.primaryWatts == nil {
                    try? await Task.sleep(for: .milliseconds(400))
                    monitor.refresh()
                }
            }
        }
        return Retrato(monitor, medicao: self, historico: .shared)
    }

    // MARK: laço de segundo plano

    private func pararLaco() {
        laco?.cancel()
        laco = nil
    }

    private func seguirMedindo() {
        guard !appAtivo, naTomada, !parado else { return }
        // `restart`, e não `start`: se o modo contínuo foi ligado num momento em
        // que o iOS não deixou, esta é a chance de religar.
        KeepAlive.shared.restart()
        cortesiaAte = Date.now.addingTimeInterval(25)
        guard laco == nil else { return }
        volta += 1
        let esta = volta
        laco = Task {
            await medirEmSegundoPlano()
            if volta == esta { laco = nil }
        }
    }

    /// Enquanto o carregador estiver ligado, numa **cadência adaptativa**: o caro em iOS é acordar a CPU, não o trabalho de
    /// cada leitura.
    ///
    /// - algo mudou (potência variou mais de 1 W, mudou o nível ou o estado térmico): **5 s**, para não perder o transiente
    /// - regime normal: **10 s**
    /// - três leituras seguidas praticamente iguais: **30 s**
    ///
    /// Sem o modo contínuo (localização), o iOS concede uns 30 segundos antes de suspender o processo, e o laço para antes.
    private func medirEmSegundoPlano() async {
        var antes: (watts: Double?, nivel: Int?, quente: Bool)?
        var calmas = 0

        while !Task.isCancelled {
            // o iOS pode montar a tela com o app em segundo plano, e aí ela liga a leitura de 1 em 1 segundo
            monitor.stop()
            monitor.refresh()
            guard !Task.isCancelled, naTomada, let snap = monitor.snapshot else { return }
            if !snap.externalConnected {
                try? await Task.sleep(for: .seconds(1))         // confirma em ritmo rápido
                continue
            }
            if !KeepAlive.shared.isActive, Date.now > cortesiaAte { return }

            let agora = (watts: snap.primaryWatts?.value, nivel: snap.percent, quente: monitor.isThermalStateHigh)
            var espera = 5.0
            if let antes, antes.nivel == agora.nivel, antes.quente == agora.quente {
                let variou = abs((agora.watts ?? 0) - (antes.watts ?? 0))
                calmas = variou < 0.3 ? calmas + 1 : 0
                espera = variou > 1 ? 5 : calmas >= 3 ? 30 : 10
            } else {
                calmas = 0
            }
            antes = agora
            try? await Task.sleep(for: .seconds(espera))
        }
    }
}

/// As últimas vezes que alguém acordou o app fora da tela com o carregador ligado. Aparecem nos Ajustes: é como saber, depois
/// de uma noite na tomada, se o app está voltando a medir sozinho.
enum Acordadas {
    private static let chave = "acordadas"
    private static let limite = 6

    /// "22:41 · relógio", a mais nova primeiro.
    static var lista: [String] {
        (UserDefaults.standard.array(forKey: chave) as? [[String: Any]] ?? []).compactMap { d in
            guard let em = d["em"] as? Date, let como = d["como"] as? String else { return nil }
            return "\(Fmt.quando(em)) · \(como)"
        }
    }

    static func anotar(_ como: String) {
        var l = UserDefaults.standard.array(forKey: chave) as? [[String: Any]] ?? []
        l.insert(["em": Date.now, "como": como], at: 0)
        UserDefaults.standard.set(Array(l.prefix(limite)), forKey: chave)
    }
}
