import ActivityKit
import Foundation

/// Cria, atualiza e encerra a Live Activity de carregamento.
///
/// Estratégia: a previsão vira uma data, e o próprio iOS anda com a contagem sem
/// nos consultar. Só os números medidos dependem de o app ganhar tempo de execução.
///
/// Quem mede, quando e até quando é a `Medicao`. Aqui só se desenha: a atividade
/// pode ser dispensada, ou o iOS pode encerrá-la, e a medição continua.
@MainActor
final class LiveActivityController {

    static let shared = LiveActivityController()
    private init() {}

    /// Alvo da previsão. 80% porque é onde a curva de carga vira e onde a
    /// maioria dos limites de carga do iOS segura.
    static let targetPercent = 80
    /// Intervalo mínimo entre atualizações, para não gastar a cota do sistema.
    private static let minInterval: TimeInterval = 4

    private var activity: Activity<ChargeActivityAttributes>?
    private var lastState: ChargeActivityAttributes.ContentState?
    private var lastPush: Date = .distantPast
    /// As que este processo mandou encerrar. O encerramento leva um instante, e até lá elas ainda aparecem na lista do iOS:
    /// sem isto, a troca das 7 h adotava de volta a que acabara de encerrar, e a ilha sumia.
    private var ending: Set<String> = []

    /// Motivo da última falha ao criar a atividade. `visibility` significa que o
    /// app tentou criar em background sem o privilégio de LiveActivityIntent.
    private(set) var lastFailure: String?

    /// Apresentação escolhida pelo atalho que chamou. Persistida para o app
    /// manter a escolha entre relançamentos.
    var detailedLayout: Bool {
        get { UserDefaults.standard.bool(forKey: "detailedLayout") }
        set { UserDefaults.standard.set(newValue, forKey: "detailedLayout") }
    }

    var isRunning: Bool { activity != nil }

    /// Verdadeiro enquanto um atalho está rodando. Só nesse momento, ou com o app
    /// aberto, o iOS deixa criar a atividade; fora disso `Activity.request` falha
    /// com `visibility`, e não adianta tentar.
    private var intentRunning = false
    /// A pessoa dispensou a atividade na tela de bloqueio. Com o app aberto ela
    /// não é recriada sozinha; volta quando um atalho pedir ou depois de desplugar.
    private var userDismissed = false
    /// O iOS encerra qualquer Live Activity depois de 8 h. Um atalho que rode
    /// depois de 7 h troca por uma nova antes disso.
    private static let renewAfter: TimeInterval = 7 * 3600

    func beginIntent() {
        intentRunning = true
        userDismissed = false
        // Falha de um atalho anterior não vale para este.
        lastFailure = nil
    }

    func endIntent() {
        intentRunning = false
    }

    /// Reassume a atividade que já está na tela. Precisa rodar antes de qualquer
    /// criação: num processo novo (app morto e acordado pelo atalho) a variável
    /// começa vazia, e sem isto o app criava uma segunda atividade e a antiga
    /// ficava congelada na tela de bloqueio. Se houver mais de uma, encerra as
    /// sobras.
    func adopt() {
        dropIfFinished()
        guard activity == nil else { return }
        let alive = Activity<ChargeActivityAttributes>.activities.filter {
            ($0.activityState == .active || $0.activityState == .stale) && !ending.contains($0.id)
        }
        guard let first = alive.first else { return }
        activity = first
        for extra in alive.dropFirst() {
            ending.insert(extra.id)
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Troca a atividade por uma nova quando ela passou de 7 h. Só funciona
    /// dentro de um atalho, que é quando o iOS deixa criar.
    func renewIfOld() {
        guard intentRunning, let activity,
              Date.now.timeIntervalSince(activity.attributes.startedAt) > Self.renewAfter else { return }
        endActivity()
    }

    /// O iOS encerra a atividade sozinho depois de 8 h, e a pessoa pode
    /// dispensar na tela de bloqueio. Nos dois casos a referência guardada
    /// continuava apontando para uma atividade morta: as atualizações caíam no
    /// vazio e nada a recriava enquanto o processo vivesse.
    private func dropIfFinished() {
        guard let activity else { return }
        switch activity.activityState {
        case .ended, .dismissed:
            if activity.activityState == .dismissed { userDismissed = true }
            forget()
        default:
            break
        }
    }

    /// Leva a última leitura para a atividade. Chamado pela `Medicao` a cada leitura com o carregador ligado.
    func sync(_ monitor: PowerMonitor) {
        dropIfFinished()
        guard let snap = monitor.snapshot, snap.externalConnected else { return }
        if activity == nil { adopt() }

        let state = makeState(snap, monitor: monitor)
        if let activity {
            guard shouldPush(state) else { return }
            let novo = conteudo(state)
            Task { await activity.update(novo) }
            lastPush = .now
            lastState = state
        } else if intentRunning || (Medicao.shared.appAtivo && !userDismissed && !Medicao.shared.parado) {
            start(state)
        }
    }

    func endActivity() {
        let finishing = activity
        let final = lastState
        forget()
        userDismissed = false
        guard let finishing else { return }
        ending.insert(finishing.id)
        Task {
            let content = final.map { ActivityContent(state: $0, staleDate: nil) }
            await finishing.end(content, dismissalPolicy: .immediate)
        }
    }

    // MARK: - Interno

    private func forget() {
        activity = nil
        lastState = nil
    }

    /// Depois deste prazo sem leitura nova o iOS marca os números como velhos.
    private func conteudo(_ state: ChargeActivityAttributes.ContentState) -> ActivityContent<ChargeActivityAttributes.ContentState> {
        ActivityContent(state: state,
                        staleDate: state.measuredAt.addingTimeInterval(Medicao.shared.appAtivo ? 600 : 180))
    }

    private func start(_ state: ChargeActivityAttributes.ContentState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastFailure = "as Atividades ao Vivo estão desligadas nos Ajustes do iPhone"
            return
        }
        do {
            activity = try Activity.request(attributes: ChargeActivityAttributes(startedAt: .now),
                                            content: conteudo(state), pushType: nil)
            lastState = state
            lastPush = .now
            lastFailure = nil
        } catch {
            forget()
            lastFailure = String(describing: error)
        }
    }

    /// Atualiza no ritmo mínimo, ou imediatamente quando algo relevante muda.
    private func shouldPush(_ state: ChargeActivityAttributes.ContentState) -> Bool {
        guard let last = lastState else { return true }
        if state.percent != last.percent { return true }
        if state.onHold != last.onHold { return true }
        if state.eta != last.eta { return true }
        if state.throttling != last.throttling { return true }
        if state.detailed != last.detailed { return true }
        if state.adapterName != last.adapterName || state.negotiated != last.negotiated { return true }
        // a corrente acabou de subir, logo depois de plugar
        if last.watts < 0.5, state.watts >= 0.5 { return true }
        return Date.now.timeIntervalSince(lastPush) >= Self.minInterval
    }

    private func makeState(_ snap: PowerSnapshot,
                           monitor: PowerMonitor) -> ChargeActivityAttributes.ContentState {
        let medicao = Medicao.shared
        let historico = ChargeHistoryStore.shared
        let carga = historico.openRecord
        return ChargeActivityAttributes.ContentState(
            watts: snap.primaryWatts?.value ?? 0,
            wattsLabel: snap.ondeMede,
            intoBatteryWatts: snap.batteryWatts,
            percent: snap.percent ?? 0,
            targetPercent: Self.targetPercent,
            eta: medicao.previsao.hora,
            etaStart: medicao.previsao.desde,
            onHold: medicao.emEspera,
            isWireless: snap.isWirelessInput,
            inputVoltage: snap.tensaoEntrada,
            inputCurrent: snap.usbInputCurrent,
            batteryTempC: snap.batteryTemperatureC,
            peakWatts: carga?.peak,
            throttling: monitor.isThermalStateHigh,
            adapterName: carga.map { historico.name(for: $0) } ?? "",
            negotiated: carga?.perfilCurto ?? "",
            detailed: detailedLayout,
            measuredAt: snap.date)
    }
}

/// O que a Live Activity, o relógio e os avisos tiram de uma leitura.
extension PowerSnapshot {
    /// O que o número principal mede: no cabo, a tomada; no sem fio, a bateria (não há sensor da corrente que chega na bobina).
    var ondeMede: String { externalConnected && chargerInputWatts != nil ? "na tomada" : "na bateria" }

    var tensaoEntrada: Double? { isWirelessInput ? wirelessInputVoltage : usbInputVoltage }

    /// Entra carga na bateria? A leitura do iOS ou, na falta dela, a corrente.
    var entrando: Bool { isCharging || (batteryWatts ?? 0) > 0.5 }
}
