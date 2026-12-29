import Foundation
import UserNotifications

/// Quando avisar. Só a regra, sem nada do iOS.
///
/// Cada aviso sai uma vez por carga. O que já passou quando a carga começou não vira aviso: plugar com 82% não diz "chegou
/// a 80%". O estado vai para o disco, porque o iOS pode fechar o app no meio da carga e um atalho trazê-lo de volta.
struct RegrasAvisos: Codable, Equatable {
    enum Aviso: Equatable {
        case nivel                       // chegou ao alvo da previsão
        case limite                      // parou acima do alvo: o limite de carga do iPhone
        case cheia
        case parou                       // parou antes do alvo, com o carregador ligado
        case quente
    }

    struct Leitura {
        var quando: Date
        var nivel: Int
        var cheia = false
        /// Está entrando carga na bateria.
        var entrando = true
        var temperatura: Double?
        /// O iOS declarou calor sério: ele corta a potência.
        var calor = false
    }

    static let quenteC = 40.0
    static let esfriouC = 37.0

    private var carga: UUID?
    private var nivelInicial = 0
    private var avisouNivel = false
    private var avisouFim = false
    private var avisouParou = false
    private var paradas = 0
    private var avisouQuente = false
    /// Já entrou carga por 2 min seguidos: antes disso, "parou" não quer dizer nada.
    private var carregou = false
    private var entrandoDesde: Date?
    private var paradaDesde: Date?
    private var quenteDesde: Date?

    /// `avisaNivel`: o aviso do alvo está ligado nos Ajustes. Se o limite de carga for o próprio alvo, um aviso só basta.
    mutating func leitura(_ l: Leitura, carga id: UUID, nivelInicial inicio: Int, alvo: Int, avisaNivel: Bool) -> [Aviso] {
        if carga != id {
            self = RegrasAvisos()
            carga = id
            nivelInicial = inicio
        }
        var saida: [Aviso] = []

        if !avisouNivel, nivelInicial < alvo, l.nivel >= alvo {
            avisouNivel = true
            saida.append(.nivel)
        }

        if l.entrando {
            paradaDesde = nil
            let desde = entrandoDesde ?? l.quando
            entrandoDesde = desde
            if l.quando.timeIntervalSince(desde) >= 120 { carregou = true }
            if l.quando.timeIntervalSince(desde) >= 300 { avisouParou = false }        // voltou de verdade
        } else {
            entrandoDesde = nil
            let desde = paradaDesde ?? l.quando
            paradaDesde = desde
            if carregou, !l.cheia, l.quando.timeIntervalSince(desde) >= 75 {
                if l.nivel < alvo {
                    if !avisouParou, paradas < 3 {
                        avisouParou = true
                        paradas += 1
                        saida.append(.parou)
                    }
                } else if !avisouFim {
                    avisouFim = true
                    if !(avisaNivel && avisouNivel && l.nivel <= alvo + 1) { saida.append(.limite) }
                }
            }
        }
        if l.cheia, carregou, !avisouFim {
            avisouFim = true
            saida.append(.cheia)
        }

        if l.calor || (l.temperatura ?? 0) >= Self.quenteC {
            let desde = quenteDesde ?? l.quando
            quenteDesde = desde
            if !avisouQuente, l.quando.timeIntervalSince(desde) >= 30 {
                avisouQuente = true
                saida.append(.quente)
            }
        } else {
            quenteDesde = nil
            if let t = l.temperatura, t < Self.esfriouC { avisouQuente = false }
        }
        return saida
    }
}

/// Notificações do iPhone. Com ele bloqueado e o relógio no pulso, o iOS as mostra no relógio, sem precisar de nada lá.
@MainActor
final class Avisos: NSObject, ObservableObject {
    static let shared = Avisos()

    /// As chaves nos Ajustes (@AppStorage), todas ligadas de fábrica.
    enum Chave {
        static let nivel = "aviso.nivel", fim = "aviso.fim", quente = "aviso.quente"
    }

    /// nil: ainda não foi perguntado.
    @Published private(set) var permitidos: Bool?

    private var regras: RegrasAvisos
    private static let chaveRegras = "avisos.estado"

    private override init() {
        regras = UserDefaults.standard.data(forKey: Self.chaveRegras)
            .flatMap { try? JSONDecoder().decode(RegrasAvisos.self, from: $0) } ?? RegrasAvisos()
        super.init()
    }

    /// No init do App.
    func ligar() {
        UserDefaults.standard.register(defaults: [Chave.nivel: true, Chave.fim: true, Chave.quente: true])
        UNUserNotificationCenter.current().delegate = self
    }

    /// Pergunta uma vez; depois, só confere.
    func pedirPermissao() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await conferir()
    }

    func conferir() async {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: permitidos = nil
        case .denied: permitidos = false
        default: permitidos = true
        }
    }

    func leitura(_ snap: PowerSnapshot, carga: ChargeRecord, calor: Bool) {
        guard let nivel = snap.percent else { return }
        let ligado = UserDefaults.standard.bool(forKey:)
        let antes = regras
        let l = RegrasAvisos.Leitura(quando: snap.date, nivel: nivel, cheia: snap.fullyCharged, entrando: snap.entrando,
                                     temperatura: snap.batteryTemperatureC, calor: calor)
        let novos = regras.leitura(l, carga: carga.id, nivelInicial: carga.startPercent ?? nivel,
                                   alvo: LiveActivityController.targetPercent, avisaNivel: ligado(Chave.nivel))
        if regras != antes, let d = try? JSONEncoder().encode(regras) { UserDefaults.standard.set(d, forKey: Self.chaveRegras) }

        let t = snap.batteryTemperatureC
        /// Parou por calor? O limite de carga também para, e aí a bateria costuma estar morna.
        func porCalor(acimaDe c: Double) -> String? {
            guard calor || (t ?? 0) >= c else { return nil }
            return "Deve ser calor" + (t.map { ": a bateria está em \(Fmt.graus($0))." } ?? ".")
        }
        for aviso in novos {
            switch aviso {
            case .nivel:
                guard ligado(Chave.nivel) else { continue }
                mandar("nivel", "Bateria em \(nivel)%", Self.resumo(snap, carga))
            case .limite:
                guard ligado(Chave.fim) else { continue }
                // o carregamento otimizado também segura, sempre em 80%
                let limite = nivel <= 81 ? "É o limite de carga ou o carregamento otimizado do iPhone." : "É o limite de carga do iPhone."
                mandar("fim", "A carga parou em \(nivel)%",
                       (porCalor(acimaDe: RegrasAvisos.quenteC) ?? limite) + " " + Self.resumo(snap, carga))
            case .cheia:
                guard ligado(Chave.fim) else { continue }
                mandar("fim", "Bateria cheia", Self.resumo(snap, carga))
            case .parou:
                guard ligado(Chave.fim) else { continue }
                mandar("fim", "Parou de carregar em \(nivel)%", "O carregador continua ligado, mas nada entra na bateria."
                       + (porCalor(acimaDe: RegrasAvisos.esfriouC).map { " " + $0 } ?? ""))
            case .quente:
                guard ligado(Chave.quente) else { continue }
                mandar("quente", "Bateria quente" + (t.map { ": \(Fmt.graus($0))" } ?? ""),
                       !snap.entrando ? "A carga está parada até ela esfriar."
                           : calor ? "O iPhone está cortando a potência da carga."
                           : "Entram \(Fmt.w(snap.batteryWatts)) nela. Mais quente que isso, o iPhone corta a potência.")
            }
        }
    }

    /// "Levou 1h 02min desde 23%, com pico de 21,4 W."
    private static func resumo(_ snap: PowerSnapshot, _ carga: ChargeRecord) -> String {
        var s = "Levou " + Fmt.duracao(snap.date.timeIntervalSince(carga.start))
        if let p = carga.startPercent { s += " desde \(p)%" }
        if let w = carga.peak { s += ", com pico de \(Fmt.w1(w))" }
        return s + "."
    }

    func testar() {
        mandar("teste", "Aviso de teste", "É assim que o ChargeSpeed avisa. Com o iPhone bloqueado, aparece no relógio.", daqui: 5)
    }

    private func mandar(_ id: String, _ titulo: String, _ texto: String, daqui segundos: TimeInterval? = nil) {
        let c = UNMutableNotificationContent()
        c.title = titulo
        c.body = texto
        c.sound = .default
        c.threadIdentifier = "carga"
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: id, content: c,
            trigger: segundos.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }))
    }
}

extension Avisos: UNUserNotificationCenterDelegate {
    /// Com o app aberto o iOS não mostraria nada.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
