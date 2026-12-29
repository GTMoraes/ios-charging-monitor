import SwiftUI
import UIKit

/// Os dois botões que o build põe na barra da tela principal (`ferramentas/ganchos.py`).
@MainActor
struct BotoesExtras: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            NavigationLink {
                HistoryView(store: .shared)
            } label: {
                Label("Histórico", systemImage: "clock.arrow.circlepath")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink {
                AjustesView()
            } label: {
                Label("Ajustes", systemImage: "gearshape")
            }
        }
    }
}

struct AjustesView: View {
    @ObservedObject private var avisos = Avisos.shared
    @ObservedObject private var relogio = PonteRelogio.shared
    @AppStorage(Avisos.Chave.nivel) private var avisaNivel = true
    @AppStorage(Avisos.Chave.fim) private var avisaFim = true
    @AppStorage(Avisos.Chave.quente) private var avisaQuente = true
    @Environment(\.scenePhase) private var fase
    /// Muda quando o app volta dos Ajustes do iPhone: as permissões são lidas de novo.
    @State private var leitura = 0

    /// A versão do original que este app contém.
    private static let original = "0.2.1"

    var body: some View {
        List {
            secaoAvisos
            secaoContinuo
            secaoRelogio
            secaoSobre
        }
        .navigationTitle("Ajustes")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: leitura) { await avisos.conferir() }
        .onChange(of: fase) { _, nova in if nova == .active { leitura += 1 } }
    }

    // MARK: avisos

    private var secaoAvisos: some View {
        Section {
            Toggle("Chegou a \(LiveActivityController.targetPercent)%", isOn: $avisaNivel)
            Toggle("Terminou ou parou de carregar", isOn: $avisaFim)
            Toggle("Bateria a \(Fmt.n(RegrasAvisos.quenteC, 0)) °C ou mais", isOn: $avisaQuente)
            switch avisos.permitidos {
            case true?: Button("Testar (bloqueie o iPhone em 5 s)") { avisos.testar() }
            case false?: Button("Liberar as notificações nos Ajustes do iPhone", action: abrirAjustesDoIphone)
            case nil: Button("Permitir as notificações") { Task { await avisos.pedirPermissao() } }
            }
        } header: {
            Text("Avisos")
        } footer: {
            Text("Um de cada por carga. Com o iPhone bloqueado, eles aparecem no relógio. Só saem enquanto o app está medindo.")
        }
    }

    // MARK: medir com a tela apagada

    private var secaoContinuo: some View {
        Section {
            linha("Localização", situacaoLocalizacao)
            if KeepAlive.shared.authorization != .authorizedAlways {
                Button("Mudar para Sempre nos Ajustes do iPhone", action: abrirAjustesDoIphone)
            }
            linha("Tarefas do iOS", BackgroundRefresh.situacao)
            DisclosureGroup("Quem acordou o app") {
                let vezes = Acordadas.lista
                if vezes.isEmpty { Text("Ninguém ainda.").foregroundStyle(.secondary) }
                ForEach(vezes, id: \.self) { Text($0).monospacedDigit() }
            }
            .font(.callout)
        } header: {
            Text("Medir com a tela apagada")
        } footer: {
            Text("Com a localização em Sempre, o app segue medindo na tomada e volta sozinho quando o iOS, um atalho ou o "
                 + "relógio o acorda. A sua posição não é lida nem guardada, e o GPS fica desligado.")
        }
    }

    private var situacaoLocalizacao: String {
        switch KeepAlive.shared.authorization {
        case .authorizedAlways: return KeepAlive.shared.lastError.map { "Sempre (erro: \($0))" } ?? "Sempre"
        case .authorizedWhenInUse: return "Ao usar o app"
        case .denied, .restricted: return "negada"
        default: return "ainda não pedida"
        }
    }

    private func abrirAjustesDoIphone() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    // MARK: relógio e sobre

    private var secaoRelogio: some View {
        Section("Apple Watch") {
            linha("App do relógio", situacaoRelogio)
            if relogio.situacao == .instalado {
                linha("Último pedido", relogio.ultimoPedido ?? "nenhum ainda")
            }
        }
    }

    private var situacaoRelogio: String {
        switch relogio.situacao {
        case .conferindo: return "conferindo…"
        case .semRelogio: return "nenhum relógio emparelhado"
        case .faltaInstalar: return "falta instalar (app Watch › Apps Disponíveis)"
        case .instalado: return "instalado"
        }
    }

    private var secaoSobre: some View {
        Section("Sobre") {
            linha("Versão", "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (original \(Self.original))")
            linha("Build", "\(BuildInfo.run) · \(BuildInfo.commit)")
            linha("Compilado em", BuildInfo.date)
            LinhaAtualizacao()
        }
    }

    private func linha(_ rotulo: String, _ valor: String) -> some View {
        LabeledContent(rotulo, value: valor).font(.callout).monospacedDigit()
    }
}
