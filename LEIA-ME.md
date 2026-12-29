# ChargeSpeed, versão do Gabriel (iPhone e Apple Watch)

Fork do [ChargeSpeed de Greg Wilson](https://github.com/gregsramblings/ios-charging-monitor): os watts que entram no iPhone,
lidos dos sensores dele. O `README.md` é o do original. Aqui está o que este fork acrescenta. iOS 26 e watchOS 11 ou mais
novos.

- **Atividade ao Vivo** na tela de bloqueio, na Ilha Dinâmica e no Smart Stack do relógio.
- **App do Apple Watch**, que também acorda o do iPhone.
- **Avisos:** chegou a 80%, terminou ou parou de carregar, bateria a 40 °C.
- **Histórico** de cargas e comparação entre carregadores.
- **Instala e atualiza pelo link assinado** (Safari, sem TestFlight e sem AltStore).

## Uma vez só: os cinco segredos

GitHub › este repositório › **Settings › Secrets and variables › Actions › New repository secret**. São os mesmos do
Ventilador, do Nobreak e do Adaptador:

| Nome | Valor |
|---|---|
| `ASC_KEY_ID` | o Key ID da chave da API do App Store Connect |
| `ASC_ISSUER_ID` | o Issuer ID, no alto da página das Team Keys |
| `ASC_KEY_P8` | o conteúdo inteiro do `.p8` dessa chave |
| `APPLE_TEAM_ID` | o Team ID |
| `APPS_ENVIO` | no WSL do GT-SRV: `python3 ~/apps-iphone/preparar-apps.py --ver` (já copia) |

O GitHub não mostra de novo o valor de um segredo. Sem o `.p8` guardado, crie outra Team Key, função **Admin**, em App Store
Connect › Users and Access › Integrations. Não precisa criar App ID: o build cria os três.

## Instalar pela primeira vez

Para o iPhone, o do link é outro app: não substitui o da AltStore nem divide nada com ele.

1. O Bark manda **ChargeSpeed: instale por aqui**. Abra no Safari › **Instalar**.
2. Abra o app e responda aos pedidos: notificações, **Permitir**; localização, **Permitir Durante o Uso do App** e, no
   segundo pedido, **Alterar para Permitir Sempre**.
3. Ligue o carregador e veja se os watts aparecem. Só então apague o da AltStore. Se não aparecerem, não apague e avise o Claude.
4. No app **Atalhos**, as ações do app antigo deixam de valer. Troque pela do novo:
   - no atalho **Ligar Monitor de Carga**: ChargeSpeed › **Iniciar monitor de carga**;
   - na automação **carregador desconectado**: ChargeSpeed › **Parar monitor de carga**.
5. No relógio o app pode chegar sozinho. Se não chegar: iPhone › app **Watch** › **Apps Disponíveis** › Instalar.
6. ChargeSpeed › Ajustes (a engrenagem): localização **Sempre**, tarefas do iOS **prontas**, app do relógio **instalado**.

## Atualizar

```powershell
powershell -ExecutionPolicy Bypass -File C:\claudin\gtm\2026\random\chargespeed-ios\subir-atualizacao.ps1 "o que mudou"
```

Em 10 a 20 min o Bark avisa. O toque abre o app e o iPhone pergunta se quer instalar. Ele se fecha para instalar: **abra de
novo no fim**, senão ninguém mede. O relógio atualiza junto. Conferir a build: Ajustes › Sobre, e o rodapé do app do relógio.

## Como ele segue medindo com a tela apagada

Na tomada, o app fica vivo pelo modo de localização, com o GPS desligado e sem ler a posição. Se o iOS o fechar mesmo assim,
qualquer destes o traz de volta, e ele retoma a mesma atividade e a mesma carga no histórico:

| Quem | Quando |
|---|---|
| o iOS | tarefas de segundo plano, uma delas só com o iPhone na tomada; a hora é ele que escolhe |
| o relógio | ao abrir o app do relógio |
| os atalhos | ao plugar, nos níveis de bateria, ao abrir outro app |

**Ajustes › Quem acordou o app** mostra as últimas vezes. Se depois de uns dias só aparecerem o iOS e o relógio, dá para
apagar as automações de nível de bateria.

O que o iOS não deixa: **criar** a Atividade ao Vivo com o app fechado (só um atalho cria), e manter uma por mais de 8 h. Sem
ela, a medição, o histórico, os avisos e o relógio continuam.

## Apple Watch

Uma tela: a % no anel, W, V e A, a hora prevista dos 80%, o que chega à bateria e a temperatura. Rolando, o gráfico dos
últimos 10 min, desta carga (energia, pico, carregador) e, fora da tomada, a última carga. Só o iPhone tem os sensores: o
relógio pergunta a ele a cada 2 s com o app na tela. Sem resposta, ficam os últimos números, com a hora.

## Estrutura

| Pasta | O que é |
|---|---|
| `ChargeSpeed/` | o app original. **Não mude os arquivos dele** |
| `ChargeSpeed/LiveActivity/`, `ChargeSpeed/Extras/` | o que é nosso no iPhone |
| `ChargeSpeedLiveActivity/` | a extensão: tela de bloqueio, ilha e cartão do relógio |
| `Relogio/` | o app do relógio |
| `Shared/`, `Comum/` | iPhone e extensão; iPhone e relógio |
| `ferramentas/ganchos.py` | as linhas que mudam nos arquivos do original, na hora do build |
| `ferramentas/atualizacao.py`, `Extras/Atualizacao.swift` | o link assinado; iguais em todos os apps |

Por onde começar a ler: `Extras/Medicao.swift`. Toda leitura passa por ela.

## Trazer uma versão nova do original

1. `git fetch upstream` e `git merge upstream/main`. Conflito só no que os dois lados mudaram: `ChargeSpeedApp.swift`,
   `project.yml`, `.gitignore`.
2. `python3 ferramentas/ganchos.py` numa cópia: se ele parar, diz qual trecho do original mudou.
3. A versão do original que aparece em Ajustes › Sobre está em `Extras/AjustesView.swift`.
4. `chargespeed-ios\simulador\` (fora do repositório) confere os tipos e a lógica sem Mac.

O histórico veio da [contribuição nº 3](https://github.com/gregsramblings/ios-charging-monitor/pull/3), de Benjamin Sanders,
que o original ainda não juntou. Se juntar, `ganchos.py` para o build e avisa.

## Se algo não funcionar

| Sintoma | O que fazer |
|---|---|
| Build vermelho | o erro está escrito na execução "Reexecutar quando falta Mac", que o Claude lê sem login |
| "Link assinado pulado: falta o segredo" | falta um dos cinco. Depois de pôr: Actions › Run workflow |
| Os watts não aparecem no app novo | os sensores recusaram esta assinatura. Continue no da AltStore (o build gera os dois) e avise o Claude |
| A ilha congelou | a tela de bloqueio mostra a hora da última leitura. Ajustes: a localização tem de estar em **Sempre** |
| Ajustes: tarefas do iOS "não aceitas (erro 1)" | Ajustes do iPhone › Geral › Atualização em 2º Plano |
| Relógio: "O iPhone não respondeu em 12 s" | abra o ChargeSpeed uma vez no iPhone; depois disso ele acorda sozinho |
| O aviso não apareceu no relógio | com o iPhone desbloqueado, ele aparece no iPhone. App Watch › Notificações › ChargeSpeed |

## O que ainda não foi visto num aparelho (29/12/2026)

- Os sensores respondendo num app com esta assinatura.
- A medição religada pelo relógio com o app do iPhone fechado. No simulador e pela documentação da Apple, religa.
- O app do relógio e o cartão do Smart Stack na tela de verdade.
