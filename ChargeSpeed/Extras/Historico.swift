import Foundation

// Histórico de cargas. Veio da contribuição nº 3 do projeto original (Benjamin Sanders, 23/11/2026, licença MIT), que o autor
// ainda não juntou. Mudou aqui:
//  - há um histórico só por processo, alimentado pela `Medicao`, e ele grava também com o app fechado (modo contínuo);
//  - por isso o intervalo entre leituras vai até 30 s, e o que conta como vão e o jeito de resumir cargas longas mudaram;
//  - quem decide se a carga aberta continua ou é outra é o próprio histórico, não a sessão do PowerMonitor.
// Se o original juntar a contribuição, `ferramentas/ganchos.py` para o build e avisa.

/// Um ponto de uma carga: a média de `ChargeHistoryStore.bucketSeconds`.
/// Nomes curtos para o arquivo ficar pequeno.
struct ChargeSample: Codable, Equatable {
    /// Segundos desde o começo da carga.
    var t: Double
    /// Watts do número principal: na tomada com cabo, na bateria sem fio.
    var w: Double?
    /// Watts na bateria.
    var b: Double?
    /// Nível da bateria, em %.
    var p: Int?
    /// Temperatura da bateria, °C.
    var c: Double?

    var percentValue: Double? { p.map(Double.init) }
}

/// Uma carga, de plugar a desplugar.
struct ChargeRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var start: Date
    var end: Date?
    var adapterIdentity: String?
    var adapterName: String?
    /// O que o número principal mede, como o original escreve: "from charger (USB-C)" ou "into battery (MagSafe)".
    var headlineLabel: String?
    var wireless = false
    var negotiatedVolts: Double?
    var negotiatedAmps: Double?
    /// Vale o aviso do original sobre o iPhone 18 Pro Max, que acima de uns 30 W lê metade.
    var mayReadHalf = false
    /// Maior número principal, pela mediana de três leituras (o mesmo filtro do pico da tela).
    var peak: Double?
    var note: String?
    /// O carregador que você disse que foi, uma chave do `ChargeHistoryStore`. Vale mais que o reconhecido: os sem fio
    /// informam todos a mesma coisa.
    var chargerOverride: String?
    var samples: [ChargeSample] = []

    var isOpen: Bool { end == nil }
    /// De plugar até a última leitura, com os vãos.
    var recordedSpan: TimeInterval { samples.last?.t ?? 0 }
    var startPercent: Int? { samples.first { $0.p != nil }?.p }
    var endPercent: Int? { samples.last { $0.p != nil }?.p }
    var negotiatedWatts: Double? { negotiatedVolts.flatMap { v in negotiatedAmps.map { v * $0 } } }
    var headlineIsChargerInput: Bool { headlineLabel?.hasPrefix("from charger") ?? false }
    /// O que o carregador negociou, "9 V × 2,22 A". Vazio quando o iPhone não informa.
    var perfilCurto: String {
        guard let v = negotiatedVolts, let a = negotiatedAmps else { return "" }
        return "\(Fmt.n(v, v == v.rounded() ? 0 : 1))\u{A0}V × \(Fmt.a(a))"
    }
    /// "9 V × 2,22 A = 20 W".
    var perfil: String { negotiatedWatts.map { "\(perfilCurto) = \(Fmt.n($0, 0))\u{A0}W" } ?? "" }
    var averageWatts: Double? { Self.mean(samples.compactMap(\.w).filter { $0 > 0.05 }) }
    var averageBatteryWatts: Double? { Self.mean(samples.compactMap(\.b).filter { $0 > 0.05 }) }
    var maxBatteryTemperature: Double? { samples.compactMap(\.c).max() }

    /// Energia que entrou na bateria: os watts somados no tempo. Os vãos (app sem medir) ficam de fora, não são inventados;
    /// numa carga que o app não acompanhou inteira, o número sai menor que o real.
    var energyIntoBatteryWh: Double? {
        var wh = 0.0, any = false
        for (a, z) in zip(samples, samples.dropFirst()) {
            guard let wa = a.b, let wz = z.b else { continue }
            let dt = z.t - a.t
            guard dt > 0, dt <= Self.gapSeconds else { continue }
            wh += (wa + wz) / 2 * dt / 3600
            any = true
        }
        return any ? wh : nil
    }

    /// % por hora, da primeira à última leitura. Vale mesmo com vãos: as duas pontas foram medidas.
    var percentPerHour: Double? {
        guard let s = startPercent, let e = endPercent, e > s,
              let t0 = samples.first(where: { $0.p != nil })?.t,
              let t1 = samples.last(where: { $0.p != nil })?.t, t1 - t0 > 60 else { return nil }
        return Double(e - s) / ((t1 - t0) / 3600)
    }

    /// Média do número principal numa faixa da bateria. A potência cai conforme a bateria enche: duas cargas só se comparam
    /// na mesma faixa.
    func averageWatts(percentRange r: ClosedRange<Int>) -> Double? {
        Self.mean(samples.filter { $0.p.map(r.contains) ?? false }.compactMap(\.w).filter { $0 > 0.05 })
    }

    static func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

    /// Mais que isto entre dois pontos é um vão: o app não estava medindo. Em segundo plano as leituras vêm a cada 5 a 30 s,
    /// e o resumo das cargas longas deixa pontos a até 60 s um do outro.
    static let gapSeconds: TimeInterval = 90
}

/// Guarda todas as cargas, só neste iPhone. As encerradas ficam num arquivo, gravado quando a lista muda; a aberta tem o
/// seu, gravado a cada 30 s, para uma carga longa custar pouco.
@MainActor
final class ChargeHistoryStore: ObservableObject {
    static let shared = ChargeHistoryStore()

    /// Da mais nova para a mais antiga. A aberta, se houver, é a primeira.
    @Published private(set) var records: [ChargeRecord] = []
    /// Os nomes que você deu, pela chave do carregador.
    @Published private(set) var nicknames: [String: String] = [:]

    static let bucketSeconds: TimeInterval = 10
    static let maxRecords = 200
    /// 4 h de 10 em 10 s. Cargas mais longas são resumidas de 2 em 2 pontos.
    static let maxSamples = 1440

    private var bucket: [(date: Date, w: Double?, b: Double?, p: Int?, c: Double?)] = []
    private var recentHeadline: [Double] = []
    private var lastOpenSave = Date.distantPast
    /// A carga aberta que veio do arquivo já foi conferida com a primeira leitura deste processo.
    private var conferida = false
    /// O carregador pode ter sido trocado sem ninguém ver: o app acabou de abrir, ou a tomada piscou.
    private var duvida = true
    /// Leituras seguidas com outro carregador, enquanto há dúvida.
    private var outroCarregador = 0
    private let dir: URL
    private var archiveURL: URL { dir.appendingPathComponent("charges.json") }
    private var openURL: URL { dir.appendingPathComponent("open-charge.json") }
    private static let nicknamesKey = "chargerNicknames"

    init() {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        dir = base.appendingPathComponent("ChargeHistory", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let decoder = JSONDecoder()
        var list = (try? Data(contentsOf: archiveURL)).flatMap { try? decoder.decode([ChargeRecord].self, from: $0) } ?? []
        if let data = try? Data(contentsOf: openURL),
           let open = try? decoder.decode(ChargeRecord.self, from: data), open.isOpen {
            list.insert(open, at: 0)
        }
        records = list
        nicknames = UserDefaults.standard.dictionary(forKey: Self.nicknamesKey) as? [String: String] ?? [:]
    }

    var openRecord: ChargeRecord? { records.first.flatMap { $0.isOpen ? $0 : nil } }
    /// A última carga que terminou.
    var ultima: ChargeRecord? { records.first { !$0.isOpen } }

    // MARK: cada leitura

    /// Uma leitura com o carregador ligado: continua a carga aberta ou começa outra.
    func leitura(_ snap: PowerSnapshot) {
        let quem = Self.identidade(snap)
        if let aberta = openRecord {
            if !conferida, eOutraCarga(aberta, snap) {
                closeOpen(at: nil)
            } else if duvida, let quem, let antes = aberta.adapterIdentity {
                if quem == antes {
                    duvida = false
                } else if Self.detalhe(quem) == Self.detalhe(antes) {
                    // Logo depois de plugar o iPhone informa o carregador pela metade: só é outro se três leituras
                    // seguidas disserem. Até lá, nada entra na carga antiga.
                    outroCarregador += 1
                    conferida = true
                    guard outroCarregador >= 3 else { return }
                    closeOpen(at: nil)
                }                       // uma informação completa contra uma pela metade não se compara: segue em dúvida
            }
        }
        conferida = true
        if openRecord == nil { begin(at: snap.date) }
        record(snap, adapterIdentity: quem)
    }

    /// A carga ficou aberta de quando o app foi fechado. É a mesma? Não, se a bateria desceu ou se passou tempo demais.
    private func eOutraCarga(_ r: ChargeRecord, _ snap: PowerSnapshot) -> Bool {
        let ultima = r.start.addingTimeInterval(r.recordedSpan)
        if snap.date.timeIntervalSince(ultima) > 4 * 3600 { return true }
        guard let antes = r.endPercent, let agora = snap.percent else { return false }
        return agora < antes - 1
    }

    /// Número de série do carregador; sem ele, "~" e o que ele informa de si.
    static func identidade(_ snap: PowerSnapshot) -> String? {
        guard let a = snap.adapter else { return nil }
        if let serie = a["SerialString"] as? String, !serie.isEmpty { return serie }
        let partes = ["Name", "Description", "Model", "AdapterID"].compactMap { k in a[k].map { String(describing: $0) } }
        return partes.isEmpty ? nil : "~" + partes.joined(separator: "|")
    }

    /// Quanto a identidade diz: 0 nada, 1 a 4 descrição (quantas partes), 9 número de série.
    private static func detalhe(_ quem: String?) -> Int {
        guard let quem else { return 0 }
        return quem.hasPrefix("~") ? quem.split(separator: "|").count : 9
    }

    /// A tomada piscou (uma ou duas leituras sem carregador): pode ter sido uma troca rápida.
    func piscou() {
        duvida = true
        outroCarregador = 0
    }

    /// O carregador saiu. `data` nil: saiu com o app fechado, e a carga termina na última leitura que ela tem.
    func encerrar(em data: Date?) { closeOpen(at: data) }

    /// Grava o que está na memória, por exemplo quando o app sai da tela.
    func flush() {
        guard var r = openRecord else { return }
        appendBucket(to: &r)
        records[0] = r
        saveOpen(force: true)
    }

    /// (quando, watts do número principal) da carga aberta, dos últimos `segundos`.
    func ultimos(_ segundos: TimeInterval, agora: Date = .now) -> [(quando: Date, watts: Double)] {
        guard let r = openRecord else { return [] }
        var pontos = r.samples.reversed().prefix { agora.timeIntervalSince(r.start) - $0.t <= segundos }
            .compactMap { s in s.w.map { (quando: r.start.addingTimeInterval(s.t), watts: $0) } }
        pontos.reverse()
        if let w = ChargeRecord.mean(bucket.compactMap(\.w)), let em = bucket.last?.date { pontos.append((em, w)) }
        return pontos
    }

    // MARK: carregadores

    /// O carregador reconhecido: o número de série (ou o que ele informa), senão o nome.
    func detectedKey(_ r: ChargeRecord) -> String { r.adapterIdentity ?? r.adapterName ?? "unknown" }

    /// A chave para agrupar: a sua escolha, senão o reconhecido.
    func chargerKey(_ r: ChargeRecord) -> String { r.chargerOverride ?? detectedKey(r) }

    func name(for r: ChargeRecord) -> String { name(forKey: chargerKey(r)) }

    func name(forKey key: String) -> String {
        if let n = nicknames[key] { return n }
        if let r = records.first(where: { detectedKey($0) == key }) {
            return r.adapterName ?? (r.wireless ? "Carregador sem fio" : "Carregador desconhecido")
        }
        return "Carregador"
    }

    /// Os carregadores a que uma carga pode pertencer: reconhecidos, já escolhidos e os que você criou. Por nome.
    var chargerChoices: [String] {
        let keys = Set(records.map(detectedKey) + records.map(chargerKey)
                       + nicknames.keys.filter { $0.hasPrefix(Self.userKeyPrefix) })
        return keys.sorted { name(forKey: $0).localizedCaseInsensitiveCompare(name(forKey: $1)) == .orderedAscending }
    }

    private static let userKeyPrefix = "user:"

    /// Cria um carregador que só existe porque você disse, e devolve a chave dele.
    func newCharger(named name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = Self.userKeyPrefix + UUID().uuidString
        setNickname(trimmed, for: key)
        return key
    }

    /// Diz de qual carregador foi a carga; a chave do reconhecido (ou nil) desfaz a escolha.
    func setCharger(_ key: String?, for id: UUID) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        let override = key == detectedKey(records[i]) ? nil : key
        guard records[i].chargerOverride != override else { return }
        records[i].chargerOverride = override
        if records[i].isOpen { saveOpen(force: true) } else { saveArchive() }
    }

    func setNickname(_ name: String, for key: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        nicknames[key] = trimmed.isEmpty ? nil : trimmed
        UserDefaults.standard.set(nicknames, forKey: Self.nicknamesKey)
    }

    func setNote(_ note: String, for id: UUID) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard records[i].note ?? "" != trimmed else { return }
        records[i].note = trimmed.isEmpty ? nil : trimmed
        if records[i].isOpen { saveOpen(force: true) } else { saveArchive() }
    }

    func delete(_ ids: Set<UUID>) {
        records.removeAll { ids.contains($0.id) && !$0.isOpen }
        saveArchive()
    }

    // MARK: Private

    private func begin(at date: Date) {
        records.insert(ChargeRecord(start: date), at: 0)
        bucket.removeAll()
        recentHeadline.removeAll()
        duvida = false
        outroCarregador = 0
        saveOpen(force: true)
    }

    private func record(_ snap: PowerSnapshot, adapterIdentity: String?) {
        guard var r = openRecord else { return }
        identificar(&r, adapterIdentity, snap)
        fill(&r, from: snap)
        let headline = snap.primaryWatts?.value
        if let headline, headline > 0 {
            recentHeadline.append(headline)
            if recentHeadline.count > 3 { recentHeadline.removeFirst(recentHeadline.count - 3) }
            if recentHeadline.count == 3 {
                let median = recentHeadline.sorted()[1]
                if median > (r.peak ?? 0) { r.peak = median }
            }
        }
        if let first = bucket.first, snap.date.timeIntervalSince(first.date) >= Self.bucketSeconds {
            appendBucket(to: &r)
        }
        bucket.append((snap.date, headline, snap.batteryWatts, snap.percent, snap.batteryTemperatureC))
        records[0] = r
        saveOpen(force: false)
    }

    /// Quem é o carregador. Nos primeiros segundos depois de plugar o iPhone diz uma coisa provisória ("usb brick"), e o
    /// nome e o número de série chegam depois: até 20 s vale a informação mais nova; daí em diante, só uma mais completa.
    private func identificar(_ r: inout ChargeRecord, _ quem: String?, _ snap: PowerSnapshot) {
        let novo = Self.detalhe(quem), antes = Self.detalhe(r.adapterIdentity)
        if novo > antes || (novo == antes && snap.date.timeIntervalSince(r.start) < 20) {
            r.adapterIdentity = quem
            r.adapterName = snap.adapterName ?? snap.adapterDescription ?? r.adapterName
        } else if let nome = snap.adapterName {
            r.adapterName = nome
        }
    }

    /// A tensão também começa em 5 V e sobe quando o carregador negocia: fica o melhor perfil visto, não o primeiro.
    private func fill(_ r: inout ChargeRecord, from snap: PowerSnapshot) {
        if snap.isWirelessInput || snap.adapterIsWireless { r.wireless = true }
        if !r.headlineIsChargerInput, let label = snap.primaryWatts?.label { r.headlineLabel = label }
        if let n = snap.adapterNegotiated {
            let v = Double(n.voltage_mV) / 1000, a = Double(n.current_mA) / 1000
            if v * a > (r.negotiatedWatts ?? 0) {
                r.negotiatedVolts = v
                r.negotiatedAmps = a
            }
        }
        if snap.mayReadHalf { r.mayReadHalf = true }
    }

    private func appendBucket(to r: inout ChargeRecord) {
        guard let first = bucket.first, let last = bucket.last else { return }
        let mid = first.date.addingTimeInterval(last.date.timeIntervalSince(first.date) / 2)
        r.samples.append(ChargeSample(t: mid.timeIntervalSince(r.start),
                                      w: ChargeRecord.mean(bucket.compactMap(\.w)),
                                      b: ChargeRecord.mean(bucket.compactMap(\.b)),
                                      p: bucket.last { $0.p != nil }?.p,
                                      c: ChargeRecord.mean(bucket.compactMap(\.c))))
        if r.samples.count > Self.maxSamples { r.samples = Self.thin(r.samples) }
        bucket.removeAll()
    }

    /// Junta os pontos vizinhos de 2 em 2, nunca por cima de um vão. Pontos já a mais de 30 s ficam como estão: juntá-los
    /// de novo criaria vãos que não existiram.
    static func thin(_ s: [ChargeSample]) -> [ChargeSample] {
        var out: [ChargeSample] = []
        var i = 0
        while i < s.count {
            if i + 1 < s.count, s[i + 1].t - s[i].t <= 30 {
                let a = s[i], z = s[i + 1]
                out.append(ChargeSample(t: (a.t + z.t) / 2,
                                        w: ChargeRecord.mean([a.w, z.w].compactMap { $0 }),
                                        b: ChargeRecord.mean([a.b, z.b].compactMap { $0 }),
                                        p: z.p ?? a.p,
                                        c: ChargeRecord.mean([a.c, z.c].compactMap { $0 })))
                i += 2
            } else {
                out.append(s[i])
                i += 1
            }
        }
        return out
    }

    private func closeOpen(at date: Date?) {
        guard var r = openRecord else { return }
        appendBucket(to: &r)
        r.end = date ?? r.start.addingTimeInterval(r.samples.last?.t ?? 0)
        records.removeFirst()
        try? FileManager.default.removeItem(at: openURL)
        // Menos de uns 30 s de leituras é o cabo encostando, não uma carga.
        if r.samples.count >= 3 { records.insert(r, at: 0) }
        if records.count > Self.maxRecords { records.removeLast(records.count - Self.maxRecords) }
        recentHeadline.removeAll()
        saveArchive()
    }

    private func saveOpen(force: Bool) {
        guard let r = openRecord, force || Date().timeIntervalSince(lastOpenSave) >= 30 else { return }
        lastOpenSave = Date()
        write(r, to: openURL)
    }

    private func saveArchive() { write(records.filter { !$0.isOpen }, to: archiveURL) }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        if let data = try? JSONEncoder().encode(value) { try? data.write(to: url, options: .atomic) }
    }
}
