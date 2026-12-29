import Charts
import SwiftUI

// As telas do histórico: também da contribuição nº 3 do original (ver Historico.swift), em português.

// MARK: Lista

struct HistoryView: View {
    @ObservedObject var store: ChargeHistoryStore
    @State private var selection = Set<UUID>()
    @State private var editMode: EditMode = .inactive
    @State private var comparing: ComparePair?
    @State private var renaming: ChargerSummary?
    @State private var newName = ""

    var body: some View {
        // Seleção só na hora de comparar: uma List com seleção transforma o toque na linha em marcar, e o NavigationLink
        // não abriria a carga.
        List(selection: editMode.isEditing ? $selection : nil) {
            if store.records.isEmpty {
                Section {
                    Text("Nenhuma carga ainda. Cada uma é gravada enquanto o ChargeSpeed mede, com o app aberto ou fechado.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            let chargers = ChargerSummary.make(store)
            if !chargers.isEmpty {
                Section {
                    ForEach(chargers) { chargerRow($0) }
                    if chargers.count >= 2 {
                        NavigationLink {
                            ChargerCompareView(store: store, a: chargers[0].id, b: chargers[1].id)
                        } label: {
                            Label("Comparar carregadores", systemImage: "chart.xyaxis.line")
                        }
                    }
                } header: {
                    Text("Carregadores")
                } footer: {
                    Text("Toque num carregador para dar um nome a ele. Os que não informam número de série são reconhecidos pelo modelo: dois iguais aparecem como um.")
                }
            }
            if !store.records.isEmpty {
                Section {
                    ForEach(store.records) { r in
                        NavigationLink {
                            SessionDetailView(store: store, id: r.id)
                        } label: {
                            ChargeRow(record: r, name: store.name(for: r))
                        }
                        .tag(r.id)
                        .deleteDisabled(r.isOpen)
                    }
                    .onDelete { offsets in
                        store.delete(Set(offsets.map { store.records[$0].id }))
                    }
                } header: {
                    Text("Cargas")
                } footer: {
                    Text("Para comparar duas: Selecionar, marque as duas e Comparar. Um vão no gráfico é um tempo em que o app não estava medindo.")
                }
            }
        }
        .environment(\.editMode, $editMode)
        .navigationTitle("Histórico")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $comparing) { CompareView(store: store, pair: $0) }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if editMode.isEditing {
                    Button("Comparar") {
                        // A mais antiga primeiro: A e B ficam na ordem do tempo.
                        let picked = store.records.filter { selection.contains($0.id) }.reversed().map(\.id)
                        comparing = ComparePair(a: picked[0], b: picked[1])
                        editMode = .inactive
                        selection.removeAll()
                    }
                    .disabled(selection.count != 2)
                    Button("OK") {
                        editMode = .inactive
                        selection.removeAll()
                    }
                } else if store.records.count >= 2 {
                    Button("Selecionar") { editMode = .active }
                }
            }
        }
        .alert("Nome do carregador", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("ex.: Anker 65 W da mesa", text: $newName)
            Button("Salvar") { if let c = renaming { store.setNickname(newName, for: c.id) } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("O iPhone informa: \(renaming?.reportedName ?? "")")
        }
    }

    private func chargerRow(_ c: ChargerSummary) -> some View {
        Button {
            newName = store.nicknames[c.id] ?? ""
            renaming = c
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name).font(.callout.weight(.semibold)).lineLimit(1)
                    Text("\(c.count) carga\(c.count == 1 ? "" : "s") · \(c.wireless ? "sem fio" : "cabo")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("média \(HistoryFormat.watts(c.average))").font(.callout).monospacedDigit()
                    Text("pico \(HistoryFormat.watts(c.peak))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .foregroundStyle(.primary)
    }
}

struct ChargerSummary: Identifiable, Hashable {
    /// `ChargeHistoryStore.chargerKey`.
    let id: String
    let name: String
    let reportedName: String
    let count: Int
    let peak: Double?
    let average: Double?
    let wireless: Bool

    @MainActor
    static func make(_ store: ChargeHistoryStore) -> [ChargerSummary] {
        Dictionary(grouping: store.records, by: store.chargerKey)
            .map { key, rs in
                ChargerSummary(id: key, name: store.name(for: rs[0]),
                               reportedName: rs[0].adapterName ?? "nada",
                               count: rs.count,
                               peak: rs.compactMap(\.peak).max(),
                               average: ChargeRecord.mean(rs.compactMap(\.averageWatts)),
                               wireless: rs[0].wireless)
            }
            .sorted { ($0.count, $0.name) > ($1.count, $1.name) }
    }
}

struct ChargeRow: View {
    let record: ChargeRecord
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(name).font(.callout.weight(.semibold)).lineLimit(1)
                if record.isOpen {
                    Text("AGORA").font(.caption2.bold()).foregroundStyle(.green)
                }
                Spacer()
                Text("média \(HistoryFormat.watts(record.averageWatts))").font(.callout).monospacedDigit()
            }
            HStack {
                Text(HistoryFormat.quando(record.start))
                Text("· \(HistoryFormat.percentRange(record)) · \(HistoryFormat.duration(record.recordedSpan))")
                Spacer()
                Text("pico \(HistoryFormat.watts(record.peak))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            if let note = record.note {
                Text(note).font(.caption).italic().foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Uma carga

struct SessionDetailView: View {
    @ObservedObject var store: ChargeHistoryStore
    let id: UUID
    @State private var note = ""
    @State private var renaming = false
    @State private var creating = false
    @State private var newName = ""
    private static let newTag = "__new__"

    var body: some View {
        if let r = store.records.first(where: { $0.id == id }) {
            List {
                Section {
                    let series = HistoryChart.series(for: r)
                    Chart {
                        ForEach(series.flatMap { r.timePoints($0.path, series: $0.name) }) { pt in
                            LineMark(x: .value("Minutos", pt.x), y: .value("Watts", pt.y),
                                     series: .value("Trecho", pt.segment))
                                .foregroundStyle(by: .value("Medida", pt.series))
                        }
                    }
                    .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
                    .chartXAxisLabel("minutos desde que plugou")
                    .chartYAxisLabel("W")
                    .frame(height: 220)
                    if r.samples.contains(where: { $0.p != nil }) {
                        Chart(r.timePoints(\.percentValue, series: "Bateria (%)")) { pt in
                            LineMark(x: .value("Minutos", pt.x), y: .value("Bateria (%)", pt.y),
                                     series: .value("Trecho", pt.segment))
                                .interpolationMethod(.stepEnd)
                                .foregroundStyle(.secondary)
                        }
                        .chartYScale(domain: 0...100)
                        .chartYAxisLabel("%")
                        .frame(height: 80)
                    }
                } header: {
                    Text(store.name(for: r))
                }

                Section("Resumo") {
                    HistoryFormat.row("O iPhone informa", r.adapterName ?? "nada")
                    HistoryFormat.row("Tipo", r.wireless ? "Sem fio" : "Cabo")
                    HistoryFormat.row("Negociado", HistoryFormat.negotiated(r))
                    HistoryFormat.row("Bateria", HistoryFormat.percentRange(r))
                    HistoryFormat.row("Duração", HistoryFormat.duration(r.recordedSpan) + (r.isOpen ? " até agora" : ""))
                    HistoryFormat.row("Pico", HistoryFormat.watts(r.peak))
                    HistoryFormat.row("Média \(r.headlineIsChargerInput ? "na tomada" : "na bateria")", HistoryFormat.watts(r.averageWatts))
                    if r.headlineIsChargerInput {
                        HistoryFormat.row("Média na bateria", HistoryFormat.watts(r.averageBatteryWatts))
                    }
                    HistoryFormat.row("Energia na bateria", HistoryFormat.wh(r.energyIntoBatteryWh))
                    HistoryFormat.row("Velocidade", HistoryFormat.porHora(r.percentPerHour))
                    HistoryFormat.row("Temperatura máxima", HistoryFormat.graus(r.maxBatteryTemperature))
                    if r.mayReadHalf {
                        Label("Acima de uns 30 W, o iPhone 18 Pro Max mostra cerca de metade do que um medidor USB-C mostra.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Anotação") {
                    TextField("ex.: cabo da Anker, no carro", text: $note)
                        .onSubmit { store.setNote(note, for: id) }
                }

                Section {
                    Picker("Carregador usado", selection: Binding(
                        get: { store.chargerKey(r) },
                        set: { key in
                            if key == Self.newTag { newName = ""; creating = true }
                            else { store.setCharger(key, for: id) }
                        })) {
                        ForEach(store.chargerChoices, id: \.self) { key in
                            Text(store.name(forKey: key) + (key == store.detectedKey(r) ? " (reconhecido)" : "")).tag(key)
                        }
                        Text("Outro carregador…").tag(Self.newTag)
                    }
                    .pickerStyle(.menu)
                    Button("Mudar o nome de \(store.name(for: r))") {
                        newName = store.nicknames[store.chargerKey(r)] ?? ""
                        renaming = true
                    }
                } header: {
                    Text("Carregador")
                } footer: {
                    Text(r.wireless
                         ? "Os carregadores sem fio informam todos a mesma coisa (\(r.adapterName ?? "nada")): escolha aqui qual foi."
                         : "Reconhecido pelo que o carregador informa. Troque se esta carga foi em outro.")
                }
            }
            .navigationTitle(HistoryFormat.quando(r.start))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { note = r.note ?? "" }
            .onDisappear { store.setNote(note, for: id) }
            .alert("Nome do carregador", isPresented: $renaming) {
                TextField("ex.: Anker 65 W da mesa", text: $newName)
                Button("Salvar") { store.setNickname(newName, for: store.chargerKey(r)) }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("O iPhone informa: \(r.adapterName ?? "nada")")
            }
            .alert("Outro carregador", isPresented: $creating) {
                TextField("ex.: MagSafe do carro", text: $newName)
                Button("Adicionar") { if let key = store.newCharger(named: newName) { store.setCharger(key, for: id) } }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Esta carga fica guardada nele.")
            }
        } else {
            ContentUnavailableView("Carga não encontrada", systemImage: "questionmark.circle")
        }
    }
}

// MARK: Comparar duas cargas

struct ComparePair: Hashable, Identifiable {
    let a: UUID
    let b: UUID
    var id: String { "\(a)-\(b)" }
}

struct CompareView: View {
    @ObservedObject var store: ChargeHistoryStore
    let pair: ComparePair

    enum XAxis: String, CaseIterable, Identifiable {
        case time = "Tempo"
        case percent = "Nível"
        var id: Self { self }
    }
    @State private var axis: XAxis = .percent

    var body: some View {
        if let ra = store.records.first(where: { $0.id == pair.a }),
           let rb = store.records.first(where: { $0.id == pair.b }) {
            let na = "A · \(store.name(for: ra))", nb = "B · \(store.name(for: rb))"
            List {
                Section {
                    Picker("Eixo", selection: $axis) {
                        ForEach(XAxis.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Chart {
                        ForEach(points(ra, na) + points(rb, nb)) { pt in
                            LineMark(x: .value(axis.rawValue, pt.x), y: .value("Watts", pt.y),
                                     series: .value("Trecho", pt.segment))
                                .foregroundStyle(by: .value("Carga", pt.series))
                            if axis == .percent {
                                PointMark(x: .value(axis.rawValue, pt.x), y: .value("Watts", pt.y))
                                    .foregroundStyle(by: .value("Carga", pt.series))
                                    .symbolSize(16)
                            }
                        }
                    }
                    .chartForegroundStyleScale(domain: [na, nb], range: [Color.blue, Color.orange])
                    .chartXAxisLabel(axis == .time ? "minutos desde que plugou" : "nível da bateria (%)")
                    .chartYAxisLabel("W")
                    .chartLegend(position: .bottom, alignment: .leading)
                    .frame(height: 240)
                } footer: {
                    Text(axis == .percent
                         ? "Potência média em cada nível da bateria. A carga fica mais lenta conforme a bateria enche: assim a comparação é justa. O iPhone pode informar o nível de 5 em 5%."
                         : "A carga que começou com mais bateria parece mais lenta aqui. Em Nível, as duas ficam alinhadas.")
                }

                Section("Resultado") {
                    Text(verdict(ra, rb, na, nb)).font(.callout)
                    if ra.headlineIsChargerInput != rb.headlineIsChargerInput {
                        Label("Uma foi medida na tomada e a outra na bateria (cabo e sem fio). Na tomada entram as perdas: o número sai maior para a mesma velocidade.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if ra.mayReadHalf || rb.mayReadHalf {
                        Label("Acima de uns 30 W, o iPhone 18 Pro Max mostra cerca de metade do que um medidor USB-C mostra.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Lado a lado") {
                    compareRow("", "A", "B", bold: true)
                    compareRow("Carregador", store.name(for: ra), store.name(for: rb))
                    compareRow("Quando", HistoryFormat.quando(ra.start), HistoryFormat.quando(rb.start))
                    compareRow("Tipo", ra.wireless ? "Sem fio" : "Cabo", rb.wireless ? "Sem fio" : "Cabo")
                    compareRow("Negociado", HistoryFormat.negotiated(ra), HistoryFormat.negotiated(rb))
                    compareRow("Bateria", HistoryFormat.percentRange(ra), HistoryFormat.percentRange(rb))
                    compareRow("Duração", HistoryFormat.duration(ra.recordedSpan), HistoryFormat.duration(rb.recordedSpan))
                    compareRow("Pico", HistoryFormat.watts(ra.peak), HistoryFormat.watts(rb.peak))
                    compareRow("Média", HistoryFormat.watts(ra.averageWatts), HistoryFormat.watts(rb.averageWatts))
                    compareRow("Na bateria", HistoryFormat.watts(ra.averageBatteryWatts), HistoryFormat.watts(rb.averageBatteryWatts))
                    compareRow("Energia", HistoryFormat.wh(ra.energyIntoBatteryWh), HistoryFormat.wh(rb.energyIntoBatteryWh))
                    compareRow("Velocidade", HistoryFormat.porHora(ra.percentPerHour), HistoryFormat.porHora(rb.percentPerHour))
                    compareRow("Temp. máx.", HistoryFormat.graus(ra.maxBatteryTemperature), HistoryFormat.graus(rb.maxBatteryTemperature))
                    if ra.note != nil || rb.note != nil {
                        compareRow("Anotação", ra.note ?? "—", rb.note ?? "—")
                    }
                }
            }
            .navigationTitle("Comparar")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Carga não encontrada", systemImage: "questionmark.circle")
        }
    }

    private func points(_ r: ChargeRecord, _ name: String) -> [ChartPoint] {
        axis == .time ? r.timePoints(\.w, series: name) : r.percentPoints(series: name)
    }

    /// Compara a média na faixa da bateria que as duas cobriram; fora dela, a diferença vem mais de onde cada uma começou.
    private func verdict(_ ra: ChargeRecord, _ rb: ChargeRecord, _ na: String, _ nb: String) -> String {
        if let s1 = ra.startPercent, let e1 = ra.endPercent, let s2 = rb.startPercent, let e2 = rb.endPercent {
            let lo = max(min(s1, e1), min(s2, e2)), hi = min(max(s1, e1), max(s2, e2))
            if hi > lo, let wa = ra.averageWatts(percentRange: lo...hi), let wb = rb.averageWatts(percentRange: lo...hi) {
                return "De \(lo)% a \(hi)%, a faixa que as duas cobriram: " + HistoryFormat.disputa(na, wa, nb, wb)
            }
        }
        guard let wa = ra.averageWatts, let wb = rb.averageWatts else {
            return "Ainda não há dados para comparar."
        }
        return "As duas cobriram faixas diferentes da bateria, e as médias (\(HistoryFormat.watts(wa)) e \(HistoryFormat.watts(wb))) não se comparam: a carga fica mais lenta conforme a bateria enche. Compare duas que começaram perto do mesmo nível."
    }

    private func compareRow(_ label: String, _ a: String, _ b: String, bold: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
            Text(a).foregroundStyle(bold ? .blue : .primary).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).foregroundStyle(bold ? .orange : .primary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(bold ? .callout.weight(.semibold) : .callout)
        .monospacedDigit()
        .lineLimit(2)
    }
}

// MARK: Comparar dois carregadores

/// Junta todas as cargas de cada carregador. A média é por nível da bateria: a comparação é justa mesmo que o iPhone
/// estivesse mais cheio numa vez que na outra.
struct ChargerCompareView: View {
    @ObservedObject var store: ChargeHistoryStore
    @State private var a: String
    @State private var b: String

    init(store: ChargeHistoryStore, a: String, b: String) {
        self.store = store
        _a = State(initialValue: a)
        _b = State(initialValue: b)
    }

    var body: some View {
        let chargers = ChargerSummary.make(store)
        let ra = store.records.filter { store.chargerKey($0) == a && !$0.samples.isEmpty }
        let rb = store.records.filter { store.chargerKey($0) == b && !$0.samples.isEmpty }
        let pa = ChargeRecord.pooled(ra), pb = ChargeRecord.pooled(rb)
        let na = "A · \(store.name(forKey: a))", nb = "B · \(store.name(forKey: b))"
        List {
            Section {
                picker("A", $a, chargers)
                picker("B", $b, chargers)
            }
            if a == b {
                Section { Text("Escolha dois carregadores diferentes.").foregroundStyle(.secondary) }
            } else {
                Section {
                    Chart {
                        ForEach(pa.percentPoints(series: na) + pb.percentPoints(series: nb)) { pt in
                            LineMark(x: .value("Nível", pt.x), y: .value("Watts", pt.y),
                                     series: .value("Trecho", pt.segment))
                                .foregroundStyle(by: .value("Carregador", pt.series))
                            PointMark(x: .value("Nível", pt.x), y: .value("Watts", pt.y))
                                .foregroundStyle(by: .value("Carregador", pt.series))
                                .symbolSize(16)
                        }
                    }
                    .chartForegroundStyleScale(domain: [na, nb], range: [Color.blue, Color.orange])
                    .chartXAxisLabel("nível da bateria (%)")
                    .chartYAxisLabel("W")
                    .chartLegend(position: .bottom, alignment: .leading)
                    .frame(height: 240)
                } footer: {
                    Text("Potência média em cada nível da bateria, somando as cargas de cada um (\(ra.count) e \(rb.count)). Quanto mais cargas, mais firme a linha.")
                }

                Section("Resultado") {
                    Text(verdict(pa, pb, na, nb)).font(.callout)
                    if Set((ra + rb).map(\.headlineIsChargerInput)).count > 1 {
                        Label("Algumas foram medidas na tomada e outras na bateria (cabo e sem fio). Na tomada entram as perdas: o número sai maior para a mesma velocidade.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if pa.mayReadHalf || pb.mayReadHalf {
                        Label("Acima de uns 30 W, o iPhone 18 Pro Max mostra cerca de metade do que um medidor USB-C mostra.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Lado a lado") {
                    row("", "A", "B", bold: true)
                    row("Carregador", store.name(forKey: a), store.name(forKey: b))
                    row("Cargas", "\(ra.count)", "\(rb.count)")
                    row("Tipo", kind(ra), kind(rb))
                    row("Última vez", ra.first.map { HistoryFormat.quando($0.start) } ?? "—", rb.first.map { HistoryFormat.quando($0.start) } ?? "—")
                    row("Bateria", range(pa), range(pb))
                    row("Pico", HistoryFormat.watts(pa.peak), HistoryFormat.watts(pb.peak))
                    row("Média", HistoryFormat.watts(pa.averageWatts), HistoryFormat.watts(pb.averageWatts))
                    row("Na bateria", HistoryFormat.watts(pa.averageBatteryWatts), HistoryFormat.watts(pb.averageBatteryWatts))
                    row("Velocidade", rate(ra), rate(rb))
                    row("Temp. máx.", HistoryFormat.graus(pa.maxBatteryTemperature), HistoryFormat.graus(pb.maxBatteryTemperature))
                }
            }
        }
        .navigationTitle("Comparar carregadores")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func picker(_ label: String, _ sel: Binding<String>, _ chargers: [ChargerSummary]) -> some View {
        Picker(label, selection: sel) {
            ForEach(chargers) { c in
                Text("\(c.name) (\(c.count))").tag(c.id)
            }
        }
        .pickerStyle(.menu)
    }

    private func verdict(_ pa: ChargeRecord, _ pb: ChargeRecord, _ na: String, _ nb: String) -> String {
        let psA = pa.samples.compactMap(\.p), psB = pb.samples.compactMap(\.p)
        if let a0 = psA.min(), let a1 = psA.max(), let b0 = psB.min(), let b1 = psB.max() {
            let lo = max(a0, b0), hi = min(a1, b1)
            if hi > lo, let wa = pa.averageWatts(percentRange: lo...hi), let wb = pb.averageWatts(percentRange: lo...hi) {
                return "De \(lo)% a \(hi)%, a faixa em que os dois já foram vistos: " + HistoryFormat.disputa(na, wa, nb, wb)
            }
        }
        return "Os dois ainda não foram vistos na mesma faixa da bateria, então não dá para comparar. Carregue com cada um a partir de um nível parecido."
    }

    private func kind(_ rs: [ChargeRecord]) -> String {
        let w = Set(rs.map(\.wireless))
        return w.count > 1 ? "Os dois" : (w.first == true ? "Sem fio" : "Cabo")
    }

    private func range(_ r: ChargeRecord) -> String {
        let ps = r.samples.compactMap(\.p)
        guard let lo = ps.min(), let hi = ps.max() else { return "—" }
        return "\(lo)–\(hi)%"
    }

    private func rate(_ rs: [ChargeRecord]) -> String {
        HistoryFormat.porHora(ChargeRecord.mean(rs.compactMap(\.percentPerHour)))
    }

    private func row(_ label: String, _ a: String, _ b: String, bold: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
            Text(a).foregroundStyle(bold ? .blue : .primary).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).foregroundStyle(bold ? .orange : .primary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(bold ? .callout.weight(.semibold) : .callout)
        .monospacedDigit()
        .lineLimit(2)
    }
}

// MARK: Dados dos gráficos

struct ChartPoint: Identifiable {
    let id = UUID()
    let x: Double
    let y: Double
    let series: String
    /// Interrompe a linha nos vãos.
    let segment: String
}

enum HistoryChart {
    struct Series {
        let name: String
        let path: KeyPath<ChargeSample, Double?>
        let color: Color
    }

    /// No cabo, o número principal é o da tomada, e a linha da bateria aparece junto; no sem fio, ele já é o da bateria.
    static func series(for r: ChargeRecord) -> [Series] {
        r.headlineIsChargerInput
            ? [Series(name: "Na tomada", path: \.w, color: .accentColor),
               Series(name: "Na bateria", path: \.b, color: .green)]
            : [Series(name: "Na bateria", path: \.w, color: .green)]
    }
}

extension ChargeRecord {
    /// Os valores contra os minutos desde que plugou, separados em trechos nos vãos.
    func timePoints(_ path: KeyPath<ChargeSample, Double?>, series: String) -> [ChartPoint] {
        var segment = 0
        var previous: Double?
        return samples.compactMap { s in
            if let previous, s.t - previous > Self.gapSeconds { segment += 1 }
            previous = s.t
            guard let y = s[keyPath: path] else { return nil }
            return ChartPoint(x: s.t / 60, y: y, series: series, segment: "\(series)#\(segment)")
        }
    }

    /// Todas as cargas de um carregador numa só, para as contas por nível. O tempo dos pontos perde o sentido: só quem usa o
    /// nível da bateria pode usar isto.
    static func pooled(_ rs: [ChargeRecord]) -> ChargeRecord {
        var p = ChargeRecord(start: rs.map(\.start).min() ?? .now)
        p.end = .now
        p.samples = rs.flatMap(\.samples)
        p.peak = rs.compactMap(\.peak).max()
        p.headlineLabel = rs.first?.headlineLabel
        p.wireless = rs.contains { $0.wireless }
        p.mayReadHalf = rs.contains { $0.mayReadHalf }
        return p
    }

    /// Média do número principal em cada nível da bateria.
    func percentPoints(series: String) -> [ChartPoint] {
        Dictionary(grouping: samples.filter { $0.p != nil && $0.w != nil }) { $0.p! }
            .compactMap { p, ss in
                Self.mean(ss.compactMap(\.w)).map { ChartPoint(x: Double(p), y: $0, series: series, segment: series) }
            }
            .sorted { $0.x < $1.x }
    }
}

// MARK: Textos

enum HistoryFormat {
    static func watts(_ w: Double?) -> String { w.map(Fmt.w1) ?? "—" }
    static func wh(_ x: Double?) -> String { x.map(Fmt.wh) ?? "—" }
    static func porHora(_ x: Double?) -> String { x.map { Fmt.n($0, 0) + " %/h" } ?? "—" }
    static func graus(_ x: Double?) -> String { x.map(Fmt.graus) ?? "—" }
    static func duration(_ s: TimeInterval) -> String { Fmt.duracao(s) }

    /// "29/12 22:08", com o ano se não for deste.
    static func quando(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.day, .month, .year], from: d)
        let ano = c.year == Calendar.current.component(.year, from: .now) ? "" : "/\(c.year ?? 0)"
        return String(format: "%02d/%02d", c.day ?? 0, c.month ?? 0) + ano + " " + Fmt.hora(d)
    }

    static func percentRange(_ r: ChargeRecord) -> String {
        switch (r.startPercent, r.endPercent) {
        case let (s?, e?): return "\(s)% → \(e)%"
        case let (s?, nil): return "de \(s)%"
        default: return "—"
        }
    }

    static func negotiated(_ r: ChargeRecord) -> String { r.perfil.isEmpty ? "—" : r.perfil }

    /// "A · Anker teve média de 18,2 W e B · Apple, de 12,1 W. A carregou 50% mais rápido."
    static func disputa(_ na: String, _ wa: Double, _ nb: String, _ wb: Double) -> String {
        let medias = "\(na) teve média de \(watts(wa)) e \(nb), de \(watts(wb))."
        let vezes = min(wa, wb) > 0 ? max(wa, wb) / min(wa, wb) : 0
        guard vezes >= 1.05 else { return medias + " Deram quase no mesmo." }
        return medias + " \(wa >= wb ? "A" : "B") carregou \(Fmt.n((vezes - 1) * 100, 0))% mais rápido."
    }

    static func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.callout)
    }
}
