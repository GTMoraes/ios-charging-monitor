import Combine
import Foundation
import UIKit
import WatchConnectivity

/// O lado do iPhone na conversa com o app do relógio.
///
/// O relógio pergunta e o iPhone responde com o que acabou de medir. O pedido acorda este app em segundo plano, então ele
/// não precisa estar aberto; e, uma vez acordado na tomada, ele segue medindo sozinho (`Medicao`).
@MainActor
final class PonteRelogio: NSObject, ObservableObject {
    static let shared = PonteRelogio()

    enum Situacao { case conferindo, semRelogio, faltaInstalar, instalado }
    @Published private(set) var situacao = Situacao.conferindo
    /// O último pedido do relógio, para conferir nos Ajustes se ele está chegando.
    @Published private(set) var ultimoPedido: String?

    /// Chamado ao abrir o app, antes de qualquer tela: acordado pelo relógio, o app roda sem tela nenhuma.
    func ligar() {
        guard WCSession.isSupported() else { situacao = .semRelogio; return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func conferir() {
        let s = WCSession.default
        guard s.activationState == .activated else { situacao = .conferindo; return }
        situacao = !s.isPaired ? .semRelogio : (s.isWatchAppInstalled ? .instalado : .faltaInstalar)
    }

    private func atender() async -> Retrato {
        // Acordado em segundo plano, o app tem poucos segundos: pede mais ao iOS.
        let tarefa = UIApplication.shared.beginBackgroundTask(withName: "relogio")
        defer { UIApplication.shared.endBackgroundTask(tarefa) }
        let inicio = Date()
        let r = await Medicao.shared.paraRelogio()
        ultimoPedido = "\(Fmt.quando(inicio)) · \(Fmt.n(Date().timeIntervalSince(inicio), 1)) s"
        return r
    }
}

// Estes avisos chegam fora da thread principal.
extension PonteRelogio: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in self.conferir() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.conferir() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Trocou de relógio: liga a sessão do novo.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            let r = await self.atender()
            replyHandler(r.dicionario)
        }
    }
}

extension Retrato {
    /// O que a última leitura do iPhone diz.
    @MainActor
    init(_ m: PowerMonitor, medicao: Medicao, historico: ChargeHistoryStore) {
        self.init()
        guard let s = m.snapshot else { return }
        em = s.date
        nivel = s.percent
        naTomada = s.externalConnected
        temperatura = s.batteryTemperatureC
        calor = m.isThermalStateHigh

        guard naTomada else {
            if let c = historico.ultima {
                ultimaEm = c.start
                ultima = HistoryFormat.percentRange(c) + " em\u{A0}" + Fmt.duracao((c.end ?? c.start).timeIntervalSince(c.start))
                    + (c.peak.map { " · pico\u{A0}" + Fmt.w1($0) } ?? "")
            }
            return
        }
        carregando = s.entrando
        emEspera = medicao.emEspera
        cheia = s.fullyCharged
        watts = s.primaryWatts?.value
        onde = s.ondeMede
        naBateria = s.batteryWatts
        volts = s.tensaoEntrada
        amperes = s.isWirelessInput ? nil : s.usbInputCurrent
        alvo = LiveActivityController.targetPercent
        previsao = medicao.previsao.hora
        semFio = s.isWirelessInput

        if let c = historico.openRecord {
            carregador = historico.name(for: c)
            perfil = c.perfil
            inicio = c.start
            nivelInicial = c.startPercent
            energia = c.energyIntoBatteryWh
            pico = c.peak
            let pontos = historico.ultimos(600, agora: s.date)
            haS = pontos.map { max(0, s.date.timeIntervalSince($0.quando)).rounded() }
            potencias = pontos.map { ($0.watts * 100).rounded() / 100 }
        }
    }
}
