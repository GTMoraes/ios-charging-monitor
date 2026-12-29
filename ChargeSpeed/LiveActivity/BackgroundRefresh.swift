import BackgroundTasks
import Foundation

/// As vezes que o próprio iOS acorda o app, sem atalho nenhum.
///
/// Duas tarefas, registradas juntas:
///
/// - `BGAppRefreshTask`: a via clássica. O iOS decide quando, aprendendo do seu
///   uso. Costuma ser espaçada e imprevisível.
/// - `BGProcessingTask` com `requiresExternalPower = true`: pede explicitamente
///   para rodar quando o aparelho está na tomada. É exatamente a nossa situação,
///   e por isso a aposta mais promissora: o iOS é bem mais generoso com tempo
///   de execução quando o telefone está carregando e parado.
///
/// Até a versão 0.2.1 da AltStore nenhuma das duas existia de fato. A AltStore acrescenta o time ao identificador do app,
/// e a lista do Info.plist continua com o original; o código montava o nome a partir do identificador e o iOS recusava,
/// sem erro nenhum. Agora o nome vem da própria lista, e o que o iOS respondeu aparece nos Ajustes.
@MainActor
enum BackgroundRefresh {

    private static let permitidas = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
    private static let refreshID = permitidas.first { $0.hasSuffix(".refresh") }
    private static let processingID = permitidas.first { $0.hasSuffix(".processing") }

    private static var registradas = 0
    private static var ultimoErro: String?

    /// O que os Ajustes mostram.
    static var situacao: String {
        if registradas < 2 { return "recusadas pelo iOS (\(registradas) de 2)" }
        return ultimoErro ?? "prontas"
    }

    /// Precisa acontecer antes do fim do launch: chamado do init do App.
    static func register() {
        registradas = 0
        for (id, como) in [(refreshID, "iOS"), (processingID, "iOS, na tomada")] {
            guard let id else { continue }
            if BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main, launchHandler: { tarefa in
                MainActor.assumeIsolated { atender(tarefa, como: como) }
            }) { registradas += 1 }
        }
    }

    static func schedule(after seconds: TimeInterval = 5 * 60) {
        let quando = Date(timeIntervalSinceNow: seconds)
        ultimoErro = nil
        if let refreshID {
            let pedido = BGAppRefreshTaskRequest(identifier: refreshID)
            pedido.earliestBeginDate = quando
            enviar(pedido)
        }
        if let processingID {
            let pedido = BGProcessingTaskRequest(identifier: processingID)
            pedido.requiresExternalPower = true
            pedido.requiresNetworkConnectivity = false
            pedido.earliestBeginDate = quando
            enviar(pedido)
        }
    }

    private static func enviar(_ pedido: BGTaskRequest) {
        do {
            try BGTaskScheduler.shared.submit(pedido)
        } catch {
            // 1: atualização em segundo plano desligada nos Ajustes; 3: identificador fora da lista do Info.plist
            ultimoErro = "não aceitas (erro \((error as NSError).code))"
        }
    }

    private static func atender(_ tarefa: BGTask, como: String) {
        // Reagenda primeiro: se o trabalho falhar, a corrente não se perde.
        schedule()
        // A atividade sobrevive ao app morto. Com o carregador ligado, esta
        // acordada é a chance de voltar a medir: com localização "Sempre" o modo
        // contínuo religa daqui mesmo, sem atalho nenhum.
        Task {
            await Medicao.shared.acordar(como)
            tarefa.setTaskCompleted(success: true)
        }
    }
}
