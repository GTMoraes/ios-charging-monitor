import SwiftUI
import UIKit
import Observation

// O mesmo arquivo serve ao Estúdio, ao Nobreak e ao Ventilador (só usa Tema.acento e Tema.texto2 do app).
// Só entra no app compilado com LINK_ASSINADO. No TestFlight e na App Store a atualização é da Apple, e ela recusa app que
// tenha "itms-services" dentro, mesmo sem uso: lá vale o fim do arquivo, que não faz nada.

#if LINK_ASSINADO

/// Atualização do app instalado pelo link assinado. O build manda o IPA para o servidor e grava, só no app assinado, o
/// endereço secreto de onde conferir (`AtualizacaoURL`, scripts/atualizacao.py). No app da AltStore ou do TestFlight esse
/// endereço não existe e nada disto aparece.
///
/// O iPhone não deixa um app se atualizar calado: ele abre o aviso "Instalar" do iOS e você confirma. No iOS 26 a
/// instalação fica parada enquanto o app estiver aberto, então ele se fecha logo depois da sua resposta.
@MainActor @Observable
final class Atualizacao {
    static let shared = Atualizacao()

    struct Versao: Decodable, Equatable {
        var build: Int
        var versao: String
        var texto: String?               // o que mudou (a mensagem do commit)
    }

    enum Fase: Equatable {
        case parada
        case esperando                   // o app está ocupado: atualiza quando terminar
        case pedindo                     // o aviso "Instalar" do iOS está na tela
        case fechando(Int)               // segundos para o app se fechar
    }

    static let endereco: URL? = (Bundle.main.object(forInfoDictionaryKey: "AtualizacaoURL") as? String).flatMap { URL(string: $0) }
    static let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0

    /// A versão mais nova que a deste app; nil = já é a mais nova, ou ainda não conferiu.
    private(set) var nova: Versao?
    private(set) var fase = Fase.parada
    private(set) var procurando = false
    /// A build em que você tocou em "Depois": a faixa some até abrir o app de novo ou sair outra.
    private var adiada = 0

    /// O app está no meio de alguma coisa que não pode ser fechada? Cada app diz a sua.
    @ObservationIgnored var ocupado: () -> Bool = { false }
    /// Como o app mostra um aviso simples.
    @ObservationIgnored var avisar: (String) -> Void = { _ in }
    /// O que lembrar na hora de fechar (opcional).
    @ObservationIgnored var lembrete: String?
    /// O que o app faz antes de se fechar (opcional).
    @ObservationIgnored var antesDeFechar: () -> Void = {}

    @ObservationIgnored private var conferidoEm = Date.distantPast
    @ObservationIgnored private var tarefa: Task<Void, Never>?
    @ObservationIgnored private var avisoNaTela = false

    var mostrarFaixa: Bool {
        if fase != .parada { return true }
        guard let nova else { return false }
        return nova.build != adiada
    }

    // MARK: conferir

    /// Confere no servidor, no máximo a cada 10 min; com `agora`, na hora e dizendo o resultado.
    func procurar(agora: Bool = false) async {
        guard let base = Self.endereco, !procurando else { return }
        guard agora || Date().timeIntervalSince(conferidoEm) > 600 else { return }
        procurando = true
        defer { procurando = false }
        do {
            let pedido = URLRequest(url: base.appendingPathComponent("versao.json"),
                                    cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            let (dados, resposta) = try await URLSession.shared.data(for: pedido)
            guard (resposta as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let v = try JSONDecoder().decode(Versao.self, from: dados)
            conferidoEm = Date()
            nova = v.build > Self.build ? v : nil
            if agora {
                adiada = 0
                if nova == nil { avisar("Você já tem a versão mais nova (build \(Self.build)).") }
            }
        } catch {
            if agora { avisar("Não consegui conferir se há versão nova. Confira a internet e tente de novo.") }
        }
    }

    /// O toque no aviso do Bark abre <esquema>://atualizar. Devolve se o endereço era esse.
    func abriu(_ url: URL) -> Bool {
        guard url.host == "atualizar", Self.endereco != nil else { return false }
        Task { @MainActor in
            // o app também confere ao abrir: espera essa terminar, senão a resposta dela se perderia
            while procurando { try? await Task.sleep(nanoseconds: 200_000_000) }
            await procurar(agora: true)
            atualizar()
        }
        return true
    }

    // MARK: atualizar

    func atualizar() {
        guard nova != nil, fase == .parada else { return }
        fase = .esperando
        tarefa?.cancel()
        tarefa = Task { @MainActor in
            // fora da tela o iOS não abre o aviso; ocupado, a instalação interromperia o que você está fazendo
            if await livrar({ self.ocupado() || UIApplication.shared.applicationState != .active }) { pedirInstalacao() }
        }
    }

    /// Espera enquanto `impedido` (false = você cancelou). Se teve de esperar, confere de novo no fim: um trabalho que
    /// termina abre o editor dele logo em seguida.
    private func livrar(_ impedido: () -> Bool) async -> Bool {
        while impedido() {
            fase = .esperando
            repeat {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if Task.isCancelled { return false }
            } while impedido()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled { return false }
        }
        return true
    }

    private func pedirInstalacao() {
        guard let base = Self.endereco,
              let url = URL(string: "itms-services://?action=download-manifest&url="
                            + base.appendingPathComponent("manifest.plist").absoluteString) else { fase = .parada; return }
        avisoNaTela = false
        fase = .pedindo
        UIApplication.shared.open(url, options: [:]) { ok in
            Task { @MainActor in
                if !ok { self.fase = .parada; self.avisar("O iPhone não abriu a instalação. Tente de novo.") }
            }
        }
        tarefa = Task { @MainActor in
            // o aviso não apareceu em 1 min: volta ao começo, para o app não se fechar mais tarde sem motivo
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            if !Task.isCancelled, fase == .pedindo, !avisoNaTela { fase = .parada }
        }
    }

    /// Com o aviso do iOS na tela o app fica inativo; quando você responde, ele volta. É a hora de fechar.
    func faseMudou(_ f: ScenePhase) {
        guard f == .active else {
            if fase == .pedindo { avisoNaTela = true }
            if f == .background, case .fechando = fase, !ocupado() { fechar() }        // você foi ver o ícone: não precisa contar
            return
        }
        if fase == .pedindo, avisoNaTela { contarParaFechar() }
        Task { await procurar() }
    }

    /// Nunca com trabalho rodando ou editor aberto (podem ter começado com o aviso do iOS a caminho): espera e conta de novo.
    private func contarParaFechar() {
        tarefa?.cancel()
        tarefa = Task { @MainActor in
            var s = 4
            while s > 0 || ocupado() {
                if ocupado() {
                    guard await livrar(ocupado) else { return }
                    s = 4
                }
                fase = .fechando(s)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                // outro aviso do iOS ou a Central de Controle por cima: a conta para
                if UIApplication.shared.applicationState == .active { s -= 1 }
            }
            fechar()
        }
    }

    private func fechar() {
        antesDeFechar()
        exit(0)
    }

    /// "Fechar já": você respondeu ao aviso e o app não percebeu.
    func fecharJa() { if ocupado() { contarParaFechar() } else { fechar() } }

    /// "Não instalar", "Cancelar" ou "Depois".
    func cancelar() {
        tarefa?.cancel()
        tarefa = nil
        if fase == .parada { adiada = nova?.build ?? 0 }
        fase = .parada
    }
}

/// Faixa no alto do app: há versão nova, está esperando ou está fechando para instalar.
struct FaixaAtualizacao: View {
    @State private var at = Atualizacao.shared

    var body: some View {
        if at.mostrarFaixa {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.app.fill").font(.title3).foregroundStyle(Tema.acento)
                VStack(alignment: .leading, spacing: 1) {
                    Text(titulo).font(.footnote.weight(.semibold))
                    Text(detalhe).font(.caption2).foregroundStyle(Tema.texto2).lineLimit(4)
                }
                Spacer(minLength: 0)
                botoes
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
    }

    private var titulo: String {
        switch at.fase {
        case .parada: return "Atualização disponível"
        case .esperando: return "Atualiza quando o app ficar livre"
        case .pedindo: return "Toque em Instalar no aviso do iPhone"
        case .fechando(let s): return "Fechando para instalar em \(s)"
        }
    }

    private var detalhe: String {
        switch at.fase {
        case .parada:
            guard let n = at.nova else { return "" }
            let mudou = n.texto ?? ""
            return "Build \(n.build)" + (mudou.isEmpty ? "" : ": " + mudou)
        case .esperando: return "Termine o que está rodando ou aberto; a instalação começa em seguida."
        case .pedindo: return "Depois da resposta, o app se fecha sozinho para o iPhone instalar."
        case .fechando: return "Acompanhe pelo ícone na Tela de Início." + (at.lembrete.map { " " + $0 } ?? "")
        }
    }

    @ViewBuilder private var botoes: some View {
        switch at.fase {
        case .parada:
            Button("Depois") { at.cancelar() }.font(.footnote).buttonStyle(.plain).foregroundStyle(Tema.texto2)
            Button("Atualizar") { at.atualizar() }.font(.footnote.weight(.semibold)).buttonStyle(.glassProminent).tint(Tema.acento)
        case .esperando:
            Button("Cancelar") { at.cancelar() }.font(.footnote).buttonStyle(.glass)
        case .pedindo:
            Button("Fechar já") { at.fecharJa() }.font(.footnote).buttonStyle(.glass)
            Button("Cancelar") { at.cancelar() }.font(.footnote).buttonStyle(.plain).foregroundStyle(Tema.texto2)
        case .fechando:
            Button("Não instalei") { at.cancelar() }.font(.footnote).buttonStyle(.glass)
        }
    }
}

/// Linha de Ajustes › Sobre: confere na hora e atualiza.
struct LinhaAtualizacao: View {
    @State private var at = Atualizacao.shared

    var body: some View {
        if Atualizacao.endereco != nil {
            if let n = at.nova {
                Button("Atualizar para a build \(n.build)") { at.atualizar() }
            } else {
                Button(at.procurando ? "Procurando…" : "Procurar atualização") { Task { await at.procurar(agora: true) } }
                    .disabled(at.procurando)
            }
        }
    }
}

#else

@MainActor final class Atualizacao {
    static let shared = Atualizacao()
    var ocupado: () -> Bool = { false }
    var avisar: (String) -> Void = { _ in }
    var lembrete: String?
    var antesDeFechar: () -> Void = {}
    func procurar(agora: Bool = false) async {}
    func abriu(_ url: URL) -> Bool { false }
    func faseMudou(_ f: ScenePhase) {}
}

struct FaixaAtualizacao: View { var body: some View { EmptyView() } }
struct LinhaAtualizacao: View { var body: some View { EmptyView() } }

#endif
