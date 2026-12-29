import AppIntents
import Foundation

/// Ações para os Atalhos.
///
/// **Por que `LiveActivityIntent` e não `AppIntent`.** A Apple exige que o app
/// esteja em primeiro plano e visível para criar uma Live Activity localmente:
/// chamada de background, `Activity.request` falha com
/// `ActivityAuthorizationError.visibility`. `LiveActivityIntent` é a exceção
/// oficial: quando a ação é disparada pelo usuário (Atalho, Siri, widget), o
/// sistema concede ao app o privilégio de criar a atividade mesmo em background.

/// Apresentação **enxuta**, para as automações. A ilha expandida fica quase da
/// altura da compacta, então a aparição automática vira um pisca lateral em vez
/// de um card na sua cara.
struct StartChargeMonitorIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Iniciar monitor de carga"
    static var description = IntentDescription("Mostra a Live Activity de carregamento com a ilha enxuta.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await ChargeMonitorStart.run(detailed: false)
    }
}

/// Apresentação **completa**, para o Botão de Ação e o Centro de Controle,
/// quando é você que pede. Se a atividade já estiver rodando, ela apenas **troca
/// de layout sem recriar**, e recriar é o que faz a ilha expandir.
struct StartDetailedMonitorIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Iniciar monitor detalhado"
    static var description = IntentDescription("Ilha completa: barra, adaptador, perfil PD, temperatura e pico.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await ChargeMonitorStart.run(detailed: true)
    }
}

struct StopChargeMonitorIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Parar monitor de carga"
    static var description = IntentDescription("Encerra a Live Activity de carregamento.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let estava = await Medicao.shared.parar()
        return .result(dialog: estava ? "Monitor encerrado." : "Não havia monitor rodando.")
    }
}

/// Corpo comum das duas ações de início.
@MainActor
private enum ChargeMonitorStart {
    static func run(detailed: Bool) async throws -> some IntentResult & ProvidesDialog {
        let controller = LiveActivityController.shared
        controller.detailedLayout = detailed
        controller.beginIntent()
        defer { controller.endIntent() }

        // Aquecimento. Nos primeiros segundos depois de plugar a corrente ainda
        // não subiu, e num processo recém-acordado os sensores ainda não
        // responderam: a leitura crua diz 0 W e "em espera".
        guard let snap = await Medicao.shared.aquecer() else {
            return .result(dialog: "Não consegui ler os sensores.")
        }
        guard snap.externalConnected else {
            return .result(dialog: "O carregador não está conectado.")
        }

        controller.renewIfOld()
        controller.sync(PowerMonitor.shared)
        Medicao.shared.continuar("atalho")
        BackgroundRefresh.schedule(after: 60)

        if let failure = controller.lastFailure {
            return .result(dialog: "Não consegui criar a Live Activity: \(failure)")
        }

        let watts = snap.primaryWatts.map { Fmt.w($0.value) } ?? "sem leitura"
        let modo = detailed ? "detalhado" : "enxuto"
        return .result(dialog: "Monitorando: \(watts) — \(modo), \(KeepAlive.shared.statusText).")
    }
}

struct ChargeSpeedShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartChargeMonitorIntent(),
                    phrases: ["Iniciar o \(.applicationName)"],
                    shortTitle: "Iniciar monitor",
                    systemImageName: "bolt.fill")
        AppShortcut(intent: StartDetailedMonitorIntent(),
                    phrases: ["Monitor detalhado do \(.applicationName)"],
                    shortTitle: "Monitor detalhado",
                    systemImageName: "bolt.badge.checkmark")
        AppShortcut(intent: StopChargeMonitorIntent(),
                    phrases: ["Parar o \(.applicationName)"],
                    shortTitle: "Parar monitor",
                    systemImageName: "bolt.slash")
    }
}
