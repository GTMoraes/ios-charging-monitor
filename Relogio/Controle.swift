import Combine
import Foundation
import WatchConnectivity

/// O estado do app do relógio. Só o iPhone mede a própria carga, então o caminho é um só: perguntar a ele.
///
/// A pergunta acorda o ChargeSpeed no iPhone, mesmo fechado, e ele volta a medir. Acordar leva alguns segundos; enquanto
/// isso, na tela ficam os últimos números, com a hora deles.
@MainActor
final class Controle: NSObject, ObservableObject {
    static let shared = Controle()

    enum Ligacao: Equatable {
        case chamando
        case ligado
        /// Não respondeu: o motivo.
        case falhou(String)
    }

    /// A última resposta, inclusive a de antes de fechar o app. nil: nunca chegou nenhuma.
    @Published private(set) var retrato: Retrato?
    @Published private(set) var ligacao = Ligacao.chamando

    private var ciclo: Task<Void, Never>?
    private static let guardado = "retrato"

    override init() {
        super.init()
        retrato = UserDefaults.standard.dictionary(forKey: Self.guardado).flatMap(Retrato.init(dicionario:))
    }

    func ligar() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: tela

    /// Com o app na tela, pergunta a cada 2 s (a cada 5 s fora da tomada).
    func apareceu() {
        ciclo?.cancel()
        ciclo = Task { [weak self] in
            while !Task.isCancelled {
                guard let espera = await self?.conferir() else { return }
                try? await Task.sleep(for: .seconds(espera))
            }
        }
    }

    /// Pulso abaixado: para de perguntar e guarda o que tem.
    func pausou() {
        ciclo?.cancel()
        ciclo = nil
        guard var d = retrato?.dicionario else { return }
        d["gs"] = nil
        d["gw"] = nil
        UserDefaults.standard.set(d, forKey: Self.guardado)
    }

    func saiu() {
        pausou()
        ligacao = .chamando
    }

    // MARK: pergunta

    /// Uma volta; devolve em quantos segundos dar a próxima.
    private func conferir() async -> Double {
        await sessaoPronta()
        if case .falhou = ligacao, WCSession.default.isReachable { ligacao = .chamando }
        let resposta = await perguntar()
        guard !Task.isCancelled else { return 1 }
        switch resposta {
        case .success(let r):
            retrato = r
            ligacao = .ligado
            return r.naTomada ? 2 : 5
        case .failure(let falha):
            ligacao = .falhou(falha.motivo)
            return 3
        }
    }

    private func perguntar() async -> Result<Retrato, Falha> {
        let s = WCSession.default
        guard s.activationState == .activated else { return .failure(Falha(motivo: "A conversa com o iPhone não abriu.")) }
        guard s.isReachable else {
            return .failure(Falha(motivo: s.iOSDeviceNeedsUnlockAfterRebootForReachability
                ? "O iPhone reiniciou: desbloqueie ele uma vez."
                : "O iPhone está fora de alcance ou desligado."))
        }
        let resposta = UmaVez()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { k in
                resposta.guardar(k)
                Self.enviar(resposta)
            }
        } onCancel: {
            resposta.entregar(.failure(Falha(motivo: "interrompido")))
        }
    }

    // Fora da thread principal: é onde o WatchConnectivity chama as respostas.
    nonisolated private static func enviar(_ resposta: UmaVez) {
        WCSession.default.sendMessage(pedidoDeRetrato, replyHandler: { d in
            if let r = Retrato(dicionario: d) {
                resposta.entregar(.success(r))
            } else {
                resposta.entregar(.failure(Falha(motivo: "O iPhone respondeu, mas sem leitura. Abra o ChargeSpeed nele.")))
            }
        }, errorHandler: { e in
            resposta.entregar(.failure(Falha(motivo: "O iPhone não atendeu (erro \((e as NSError).code)).")))
        })
        DispatchQueue.global().asyncAfter(deadline: .now() + 12) {
            resposta.entregar(.failure(Falha(motivo: "O iPhone não respondeu em 12 s.")))
        }
    }

    /// Logo que o app abre, a sessão com o iPhone ainda está subindo.
    private func sessaoPronta() async {
        for _ in 0..<10 where WCSession.default.activationState != .activated {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}

struct Falha: Error { var motivo: String }

/// Entrega só a primeira resposta: a do iPhone, o erro, o fim do prazo ou a desistência.
private final class UmaVez: @unchecked Sendable {
    typealias Resposta = Result<Retrato, Falha>
    private let trava = NSLock()
    private var k: CheckedContinuation<Resposta, Never>?
    private var adiantada: Resposta?
    private var acabou = false

    func guardar(_ k: CheckedContinuation<Resposta, Never>) {
        trava.lock()
        if let r = adiantada {               // desistiram antes de começar
            trava.unlock()
            k.resume(returning: r)
            return
        }
        self.k = k
        trava.unlock()
    }

    func entregar(_ r: Resposta) {
        trava.lock()
        guard !acabou else { trava.unlock(); return }
        acabou = true
        let quem = k
        k = nil
        if quem == nil { adiantada = r }
        trava.unlock()
        quem?.resume(returning: r)
    }
}

extension Controle: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {}
}
