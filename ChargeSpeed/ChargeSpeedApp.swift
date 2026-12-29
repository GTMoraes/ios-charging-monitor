import SwiftUI

@main
struct ChargeSpeedApp: App {
    /// Antes de qualquer tela: acordado por um atalho, pelo relógio ou pelo iOS, o app roda sem tela nenhuma.
    init() {
        BackgroundRefresh.register()            // tem de ser antes do fim da abertura
        Avisos.shared.ligar()
        Medicao.shared.ligar()
        PonteRelogio.shared.ligar()
    }

    var body: some Scene {
        WindowGroup { RaizView() }
    }
}

/// A tela do original (`ContentView`) e o que o fork põe em volta dela.
struct RaizView: View {
    @Environment(\.scenePhase) private var fase
    @State private var avisoAtualizacao: String?
    @State private var pedindo = false

    var body: some View {
        ContentView()
            .safeAreaInset(edge: .top, spacing: 0) { FaixaAtualizacao() }
            // o toque no aviso do Bark abre chargespeed://atualizar
            .onOpenURL { url in _ = Atualizacao.shared.abriu(url) }
            .onAppear { ligarAtualizacao() }
            .onChange(of: fase, initial: true) { _, nova in
                mudouFase(nova)
                Atualizacao.shared.faseMudou(nova)
            }
            .alert("Atualização", isPresented: mostrarAviso) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(avisoAtualizacao ?? "")
            }
    }

    private func mudouFase(_ nova: ScenePhase) {
        if nova == .active {
            Medicao.shared.entrouNaTela()
            pedirPermissoes()
        } else {
            Medicao.shared.saiuDaTela()
            if nova == .background { BackgroundRefresh.schedule() }
        }
    }

    /// Os pedidos do iOS só aparecem com o app na tela, e um de cada vez: notificações, localização "Ao usar" e "Sempre".
    private func pedirPermissoes() {
        guard !pedindo else { return }
        pedindo = true
        Task {
            await Avisos.shared.pedirPermissao()
            KeepAlive.shared.requestAuthorizationIfNeeded()
            pedindo = false
        }
    }

    private var mostrarAviso: Binding<Bool> {
        Binding(get: { avisoAtualizacao != nil }, set: { if !$0 { avisoAtualizacao = nil } })
    }

    private func ligarAtualizacao() {
        Atualizacao.shared.avisar = { avisoAtualizacao = $0 }
        Atualizacao.shared.antesDeFechar = { ChargeHistoryStore.shared.flush() }
        Atualizacao.shared.lembrete = "Depois abra o ChargeSpeed de novo, para ele voltar a medir."
        Task { await Atualizacao.shared.procurar() }
    }
}
