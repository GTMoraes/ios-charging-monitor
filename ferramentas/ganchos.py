#!/usr/bin/env python3
"""Liga o que é do fork nos arquivos do ChargeSpeed original, na hora do build.

No repositório, os .swift do autor original ficam iguais aos dele: juntar uma versão nova não dá conflito. As poucas
linhas que precisam mudar neles entram aqui, na cópia que o build compila. Se uma versão nova do original mexer num
destes trechos, o build para e diz qual, em vez de sair verde sem a função.

  python3 ferramentas/ganchos.py [pasta do projeto]
"""
import pathlib, re, sys

# Energia da bateria do iPhone 17, em Wh. O original só conhece as dos Pro Max e usa a do 17 Pro Max para os outros.
# (17 Pro: 16.5, 17 Pro Max: 19.7, Air: 12.2)
BATERIA_WH = 14.3

raiz = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
monitor = raiz / "ChargeSpeed/PowerMonitor.swift"
tela = raiz / "ChargeSpeed/ContentView.swift"


def parar(motivo):
    sys.exit(f"!!! {motivo}")


def trocar(arquivo, antes, depois, oque):
    texto = arquivo.read_text()
    vezes = texto.count(antes)
    if vezes != 1:
        parar(f"{arquivo.name}: o trecho de '{oque}' aparece {vezes} vezes (esperava 1). O original mudou: "
              "ajuste ferramentas/ganchos.py")
    arquivo.write_text(texto.replace(antes, depois))
    print(f"  {arquivo.name}: {oque}")


if "Medicao.shared" in monitor.read_text():
    parar("os ganchos já estão nesta pasta. Rode numa cópia limpa do repositório")
if (raiz / "ChargeSpeed/ChargeHistory.swift").exists():
    parar("o original passou a ter o histórico de cargas (era a contribuição nº 3 dele). Fique com um só: compare com "
          "ChargeSpeed/Extras/Historico.swift e HistoricoView.swift")

print("ganchos nos arquivos do original:")

texto = monitor.read_text()
texto, vezes = re.subn(r"(let\s+batteryWattHours:\s*Double\s*=\s*\{.*?default:\s*return\s*)[0-9.]+",
                       lambda m: m.group(1) + str(BATERIA_WH), texto, count=1, flags=re.S)
if vezes != 1:
    parar("PowerMonitor.swift: batteryWattHours não encontrado. O original mudou: ajuste ferramentas/ganchos.py")
monitor.write_text(texto)
print(f"  PowerMonitor.swift: bateria de {BATERIA_WH} Wh")

trocar(monitor, "private let sensors = HIDSensors()", "private let sensors = HIDSensors.shared",
       "um leitor de sensores por processo")
trocar(monitor, "        updatePeak(snap)\n", "        updatePeak(snap)\n        Medicao.shared.leitura(self)\n",
       "cada leitura vai para a Medicao")
trocar(tela, "@StateObject private var monitor = PowerMonitor()", "@StateObject private var monitor = PowerMonitor.shared",
       "um PowerMonitor por processo")
trocar(tela, "            .toolbar {\n", "            .toolbar {\n                BotoesExtras()\n",
       "botões do Histórico e dos Ajustes")
