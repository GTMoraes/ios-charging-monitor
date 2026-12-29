import ActivityKit
import Foundation

/// Estado compartilhado entre o app e a extensão da Live Activity.
/// Este arquivo é compilado nos DOIS alvos, então não pode depender de nada do app.
///
/// O nome desta struct também está no Info.plist do app do relógio (`project.yml`,
/// WKSupportsLiveActivityLaunchAttributeTypes): é por ele que o toque no Smart Stack abre o ChargeSpeed do relógio.
struct ChargeActivityAttributes: ActivityAttributes {

    /// A parte que muda ao longo da sessão de carga.
    struct ContentState: Codable, Hashable {
        /// Watts da última medição: da tomada no cabo, na bateria no sem fio.
        var watts: Double
        /// O que `watts` mede: "na tomada" ou "na bateria".
        var wattsLabel: String
        /// Watts entrando na bateria: o número honesto para comparar carregadores,
        /// porque não mistura o consumo do aparelho.
        var intoBatteryWatts: Double?

        var percent: Int
        var targetPercent: Int

        /// Quando a carga deve alcançar `targetPercent`. O iOS renderiza a contagem
        /// sozinho, sem precisar de nenhuma atualização nossa: é o truque que faz
        /// a previsão continuar andando com o app fechado.
        var eta: Date?
        /// Início do intervalo, para a contagem e a barra.
        var etaStart: Date

        var onHold: Bool
        var isWireless: Bool
        var inputVoltage: Double?
        var inputCurrent: Double?
        var batteryTempC: Double?
        var peakWatts: Double?
        /// iOS declarou estado térmico sério/crítico: a carga está sendo cortada.
        var throttling: Bool
        /// O carregador e o que ele negociou. Ficavam nos atributos, que não mudam depois de criados: como o atalho cria a
        /// atividade no instante em que você pluga, valia a primeira leitura, de antes da negociação.
        var adapterName: String
        var negotiated: String
        /// Apresentação da ilha expandida. `false` = enxuta (só o essencial, para
        /// a aparição automática não virar um card na cara); `true` = completa.
        /// Fica no estado, e não nos atributos, justamente para poder ser trocada
        /// em pleno voo sem recriar a atividade: recriar expande a ilha.
        var detailed: Bool

        /// Instante da leitura que gerou este estado.
        var measuredAt: Date
    }

    /// Quando a atividade foi criada. O iOS encerra qualquer uma depois de 8 h.
    var startedAt: Date
}

extension ChargeActivityAttributes.ContentState {
    /// Intervalo válido para as contagens do SwiftUI, ou nil quando não há previsão.
    var etaRange: ClosedRange<Date>? {
        guard let eta, eta > etaStart else { return nil }
        return etaStart...eta
    }

    var showsETA: Bool { !onHold && etaRange != nil }
}
