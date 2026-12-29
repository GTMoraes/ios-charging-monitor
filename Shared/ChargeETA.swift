import Foundation

/// Estimativa de quanto falta para a bateria chegar num nível alvo.
///
/// Uma regra de três simples erraria muito, porque a potência de carga não é
/// constante: acima de ~50% o iPhone sai da fase de corrente constante e a
/// potência cai progressivamente. Aqui a conta é feita de 1 em 1%, aplicando
/// um fator de afunilamento a cada passo.
enum ChargeETA {

    /// Fator de potência relativo por nível de bateria. 1.0 até 50%, caindo
    /// linearmente até ~0.12 em 100%. É uma aproximação, calibrável depois com
    /// as cargas que o Histórico gravar.
    static func taper(at percent: Double) -> Double {
        if percent < 50 { return 1.0 }
        if percent > 100 { return 0.12 }
        return max(0.12, 1.0 - (percent - 50) / 50 * 0.88)
    }

    /// Momento estimado em que a bateria alcança `target`.
    /// - Parameter percent: o nível de agora; pode ter fração.
    /// - Parameter measuredWatts: potência medida AGORA, no nível `percent`.
    ///   Ela já embute o afunilamento do nível atual, por isso o fator é
    ///   normalizado pelo fator do ponto de medição.
    static func estimate(from percent: Double,
                         to target: Int,
                         measuredWatts: Double,
                         batteryWattHours: Double,
                         now: Date = .now) -> Date? {
        let end = Double(target)
        guard percent < end, measuredWatts > 0.5, batteryWattHours > 0 else { return nil }

        let reference = taper(at: percent)
        let wattHoursPerPercent = batteryWattHours / 100
        var seconds = 0.0
        var p = percent
        while p < end {
            let next = min(p.rounded(.down) + 1, end)
            let watts = measuredWatts * taper(at: (p + next) / 2) / reference
            guard watts > 0.1 else { return nil }
            seconds += (next - p) * wattHoursPerPercent / watts * 3600
            p = next
        }

        guard seconds.isFinite, seconds > 60, seconds < 24 * 3600 else { return nil }
        return now.addingTimeInterval(seconds)
    }
}

/// A hora prevista de chegar ao alvo, e quando vale a pena refazer a conta.
///
/// O iPhone pode informar a bateria de 5 em 5%, e a potência de uma leitura isolada varia uns 10%. Por isso a conta usa a
/// média do último minuto e, entre um nível e o próximo, a energia que já entrou. A hora só muda quando há motivo (mudou
/// o nível, a potência mudou de verdade ou a hora passou): refazer a cada leitura deixaria a contagem tremendo. E a
/// primeira só sai quando a corrente para de subir, uns 30 s depois de plugar: antes disso daria horas a mais.
struct Previsao {
    private(set) var hora: Date?
    /// De quando a contagem até `hora` começa.
    private(set) var desde = Date.now

    private var nivel: Int?
    private var whNoNivel = 0.0
    private var wattsUsados = 0.0
    private var minuto: [(quando: Date, watts: Double)] = []

    /// `watts`: o que entra na bateria (o consumo do aparelho não a carrega).
    mutating func leitura(nivel novo: Int, watts: Double, parada: Bool, alvo: Int, bateriaWh: Double, agora: Date) {
        if let ultima = minuto.last {
            let passou = agora.timeIntervalSince(ultima.quando)
            if passou > 90 {
                minuto.removeAll()                      // ficou sem medir: o que entrou nesse tempo não foi visto
            } else {
                whNoNivel += max(0, ultima.watts) * passou / 3600
            }
        }
        minuto.append((agora, watts))
        minuto.removeAll { agora.timeIntervalSince($0.quando) > 60 }

        let mudouNivel = novo != nivel
        if mudouNivel {
            nivel = novo
            whNoNivel = 0
        }
        guard !parada, novo < alvo else { hora = nil; return }

        let medido = agora.timeIntervalSince(minuto[0].quando)
        let recente = Self.media(minuto.filter { agora.timeIntervalSince($0.quando) <= 20 })
        let firme = abs(watts - recente) < 0.2 * recente && medido >= 15 || medido >= 50
        guard firme || hora != nil else { return }

        // a potência mudou há pouco: o minuto inteiro misturaria o antes e o depois
        let doMinuto = Self.media(minuto)
        let media = abs(recente - doMinuto) > 0.2 * doMinuto ? recente : doMinuto
        let passouDaHora = hora.map { $0 <= agora } ?? false
        let outraPotencia = firme && abs(media - wattsUsados) > 0.25 * wattsUsados
        guard mudouNivel || passouDaHora || outraPotencia || hora == nil else { return }

        let fino = min(Double(novo) + min(4.5, whNoNivel / (bateriaWh / 100)), Double(alvo) - 0.5)
        hora = ChargeETA.estimate(from: fino, to: alvo, measuredWatts: media, batteryWattHours: bateriaWh, now: agora)
        desde = agora
        wattsUsados = media
    }

    private static func media(_ l: [(quando: Date, watts: Double)]) -> Double {
        l.reduce(0.0) { $0 + $1.watts } / Double(max(l.count, 1))
    }
}
