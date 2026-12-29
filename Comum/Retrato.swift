import Foundation

/// A carga num instante: o que o iPhone mede e o relógio mostra. Vai como dicionário pelo WatchConnectivity.
struct Retrato: Equatable, Sendable {
    /// Quando o iPhone mediu.
    var em = Date.distantPast
    var nivel: Int?
    var naTomada = false
    var carregando = false
    /// Parada de propósito há mais de 45 s: limite de carga, carregamento otimizado ou calor.
    var emEspera = false
    var cheia = false

    /// O número principal e o que ele mede ("na tomada", "na bateria").
    var watts: Double?
    var onde = ""
    var naBateria: Double?
    var volts: Double?
    var amperes: Double?
    var temperatura: Double?
    /// O iPhone declarou calor sério: a potência está sendo cortada.
    var calor = false

    var alvo = 80
    /// Quando deve chegar ao alvo.
    var previsao: Date?

    var carregador = ""
    var perfil = ""
    var semFio = false
    var inicio: Date?
    var nivelInicial: Int?
    var energia: Double?
    var pico: Double?

    /// Gráfico: há quantos segundos (contados de `em`) e os watts.
    var haS: [Double] = []
    var potencias: [Double] = []

    /// Fora da tomada: a última carga, já em texto.
    var ultimaEm: Date?
    var ultima = ""

    init() {}

    var dicionario: [String: Any] {
        var d: [String: Any] = ["em": em.timeIntervalSince1970, "tom": naTomada, "car": carregando, "esp": emEspera,
                                "cheia": cheia, "calor": calor, "alvo": alvo, "sf": semFio]
        d["n"] = nivel
        d["w"] = watts
        d["wb"] = naBateria
        d["v"] = volts
        d["a"] = amperes
        d["t"] = temperatura
        d["prev"] = previsao?.timeIntervalSince1970
        d["ini"] = inicio?.timeIntervalSince1970
        d["n0"] = nivelInicial
        d["wh"] = energia
        d["pico"] = pico
        d["ult"] = ultimaEm?.timeIntervalSince1970
        for (k, texto) in [("onde", onde), ("nome", carregador), ("perfil", perfil), ("ultT", ultima)] where !texto.isEmpty {
            d[k] = texto
        }
        if !potencias.isEmpty {
            d["gs"] = haS
            d["gw"] = potencias
        }
        return d
    }

    init?(dicionario d: [String: Any]) {
        guard let em = d["em"] as? Double else { return nil }
        func data(_ k: String) -> Date? { (d[k] as? Double).map { Date(timeIntervalSince1970: $0) } }
        self.em = Date(timeIntervalSince1970: em)
        nivel = d["n"] as? Int
        naTomada = d["tom"] as? Bool ?? false
        carregando = d["car"] as? Bool ?? false
        emEspera = d["esp"] as? Bool ?? false
        cheia = d["cheia"] as? Bool ?? false
        watts = d["w"] as? Double
        onde = d["onde"] as? String ?? ""
        naBateria = d["wb"] as? Double
        volts = d["v"] as? Double
        amperes = d["a"] as? Double
        temperatura = d["t"] as? Double
        calor = d["calor"] as? Bool ?? false
        alvo = d["alvo"] as? Int ?? 80
        previsao = data("prev")
        carregador = d["nome"] as? String ?? ""
        perfil = d["perfil"] as? String ?? ""
        semFio = d["sf"] as? Bool ?? false
        inicio = data("ini")
        nivelInicial = d["n0"] as? Int
        energia = d["wh"] as? Double
        pico = d["pico"] as? Double
        haS = d["gs"] as? [Double] ?? []
        potencias = d["gw"] as? [Double] ?? []
        if haS.count != potencias.count {
            haS = []
            potencias = []
        }
        ultimaEm = data("ult")
        ultima = d["ultT"] as? String ?? ""
    }
}

/// O que o relógio manda ao iPhone: só a pergunta "como está a carga?".
let pedidoDeRetrato: [String: Any] = ["estado": true]
