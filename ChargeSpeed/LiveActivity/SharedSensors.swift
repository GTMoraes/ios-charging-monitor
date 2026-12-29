import Foundation

/// Um cliente HID por processo.
///
/// O original documenta que um segundo `IOHIDEventSystemClient` no mesmo processo lê NaN.
extension HIDSensors {
    static let shared: HIDSensors? = HIDSensors()
}

/// Um PowerMonitor por processo.
///
/// A tela do app, os atalhos, o segundo plano e o relógio leem pelo mesmo. Com um para cada, a sessão de carga, o pico e a
/// espera ficavam divididos entre eles: o da tela não sabia do que tinha passado enquanto o app estava fechado.
///
/// Quem troca `HIDSensors()` e `PowerMonitor()` por estes nos arquivos do original é o build (`ferramentas/ganchos.py`).
extension PowerMonitor {
    static let shared = PowerMonitor()
}
