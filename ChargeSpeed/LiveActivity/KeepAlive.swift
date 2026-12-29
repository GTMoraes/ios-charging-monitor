import CoreLocation
import Foundation
import UIKit

/// Mantém o app executando enquanto o carregador está conectado, para a medição
/// continuar com a tela apagada.
///
/// O iOS não tem um modo de segundo plano para "monitorar a própria bateria". O que
/// existe é o modo de localização: com atualizações de localização ativas, o
/// processo não é suspenso. É gambiarra, e vale dizer com clareza o que ela faz:
///
/// - O app **não usa** a sua localização para nada. As coordenadas chegam no
///   delegate e são descartadas na hora. Nada é lido, guardado ou enviado.
/// - A precisão pedida é a mais grosseira que o sistema oferece (3 km) e o filtro
///   de distância é de 10 km, então **o GPS não liga**. O custo fica na ordem de
///   manter o processo residente, não de rastrear posição.
/// - Fica ativo **somente enquanto o carregador está conectado**. Ao desplugar,
///   desliga junto com a medição.
///
/// **Por que "Sempre".** Com "Ao usar o app", o iOS só deixa continuar em segundo
/// plano um serviço que foi ligado com o app em uso. Quando o atalho, o relógio ou o
/// BGProcessingTask acorda o app morto, ele já está em segundo plano: o pedido
/// de localização não pega, o app volta a dormir depois de uns segundos e a ilha
/// congela até o próximo atalho. Com "Sempre" o serviço liga dali mesmo. O GPS
/// continua desligado; o que muda é que o iOS passa a mostrar, de tempos em
/// tempos, o aviso de que o app usou a localização em segundo plano.
@MainActor
final class KeepAlive: NSObject {

    static let shared = KeepAlive()

    private let manager = CLLocationManager()
    private(set) var isActive = false
    /// Último erro do Core Location, para os atalhos responderem algo útil.
    private(set) var lastError: String?

    private static let askedAlwaysKey = "askedAlwaysLocation"

    var authorization: CLAuthorizationStatus { manager.authorizationStatus }
    var isAuthorized: Bool {
        authorization == .authorizedAlways || authorization == .authorizedWhenInUse
    }

    /// Texto curto de status, para as ações dos Atalhos responderem algo útil.
    var statusText: String {
        switch authorization {
        case .notDetermined:
            return "abra o app uma vez para autorizar a localização"
        case .denied, .restricted:
            return "modo contínuo desligado (localização negada)"
        case .authorizedWhenInUse:
            return "localização em 'Ao usar': o modo contínuo só religa com o app aberto. Mude para 'Sempre'"
        default:
            if let lastError { return "modo contínuo com erro de localização (\(lastError))" }
            return isActive ? "modo contínuo ativo" : "modo contínuo pronto"
        }
    }

    private override init() {
        super.init()
        manager.delegate = self
        // O mais barato que dá: sem GPS, praticamente sem relatórios.
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = 10_000
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .other
    }

    /// Os pedidos de permissão só aparecem com o app em primeiro plano.
    /// Primeiro "Ao usar"; com ele concedido, o pedido de "Sempre" (o iOS mostra
    /// esse segundo pedido uma vez só; depois, só pelos Ajustes).
    func requestAuthorizationIfNeeded() {
        switch authorization {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            askAlwaysOnce()
        default:
            break
        }
    }

    private func askAlwaysOnce() {
        guard UIApplication.shared.applicationState == .active,
              !UserDefaults.standard.bool(forKey: Self.askedAlwaysKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.askedAlwaysKey)
        manager.requestAlwaysAuthorization()
    }

    /// Liga, se ainda não estiver ligado.
    func start() {
        guard !isActive else { return }
        restart()
    }

    /// Liga de novo mesmo que já conste como ligado. Pedir de novo é barato, e é
    /// o que conserta o caso em que o pedido anterior foi feito num momento em
    /// que o iOS não deixou.
    func restart() {
        guard isAuthorized else { return }
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
        isActive = true
    }

    func stop() {
        guard isActive else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        isActive = false
    }
}

extension KeepAlive: CLLocationManagerDelegate {
    /// As coordenadas são descartadas de propósito. O interesse é apenas no
    /// efeito colateral de manter o processo vivo.
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        lastError = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // kCLErrorLocationUnknown é transitório: o Core Location segue tentando.
        if let code = (error as? CLError)?.code, code == .locationUnknown { return }
        lastError = (error as? CLError).map { "código \($0.code.rawValue)" } ?? error.localizedDescription
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if authorization == .authorizedWhenInUse {
            // Acabou de conceder "Ao usar", com o app na frente: emenda o pedido de "Sempre".
            askAlwaysOnce()
        }
        if isAuthorized, Medicao.shared.naTomada {
            restart()
        } else if !isAuthorized {
            stop()
        }
    }
}
