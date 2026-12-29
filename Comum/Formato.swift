import Foundation

/// Números e horas em português, iguais no app, na Atividade ao Vivo e no relógio. O número e a unidade vão com espaço que
/// não quebra a linha.
enum Fmt {
    static func n(_ x: Double, _ casas: Int) -> String {
        guard x.isFinite else { return "--" }
        return String(format: "%.\(casas)f", x).replacingOccurrences(of: ".", with: ",")
    }

    static func w(_ x: Double?) -> String {
        guard let x, x.isFinite else { return "--" }
        return n(x, abs(x) < 10 ? 2 : 1) + "\u{A0}W"
    }
    /// Uma casa só, para médias e picos.
    static func w1(_ x: Double) -> String { n(x, 1) + "\u{A0}W" }
    /// Para onde o espaço é curto: "14W", "9,5W".
    static func wCurto(_ x: Double) -> String { n(x, abs(x) < 10 ? 1 : 0) + "W" }
    static func v(_ x: Double) -> String { n(x, 2) + "\u{A0}V" }
    static func a(_ x: Double) -> String { n(x, 2) + "\u{A0}A" }
    static func wh(_ x: Double) -> String { n(x, 1) + "\u{A0}Wh" }
    static func graus(_ x: Double) -> String { n(x, 1) + "\u{A0}°C" }

    /// "22:08".
    static func hora(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// "22:08", ou "28/12 22:08" se não for de hoje.
    static func quando(_ d: Date, agora: Date = .now) -> String {
        if Calendar.current.isDate(d, inSameDayAs: agora) { return hora(d) }
        let c = Calendar.current.dateComponents([.day, .month], from: d)
        return String(format: "%02d/%02d\u{A0}", c.day ?? 0, c.month ?? 0) + hora(d)
    }

    /// "48 min", "1h 02min".
    static func duracao(_ s: TimeInterval) -> String {
        let m = max(0, Int((s / 60).rounded()))
        return m >= 60 ? "\(m / 60)h\u{A0}" + String(format: "%02d", m % 60) + "min" : "\(m)\u{A0}min"
    }
}
