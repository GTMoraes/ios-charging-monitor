#!/usr/bin/env python3
"""Link assinado e aviso de atualização dos apps de iPhone. Roda no GitHub Actions; o mesmo arquivo serve a todos eles.

O IPA assinado leva dentro o UDID do iPhone (o perfil ad hoc exige), então não pode ir para o Release, que é público.
Ele vai para o MinIO do GT-SRV, num endereço que só o secret, o app assinado e você conhecem.

Secret APPS_ENVIO (gerado por scripts/preparar-apps.py, do repositório estudio-ios, rodado no GT-SRV):
  v1|<endereço de leitura>|<chave de envio>|<endereço do Bark, ou vazio>

  python3 atualizacao.py endereco <pasta> <App.app>
      Antes de assinar: grava no Info.plist de onde o app confere se há versão nova. Só o app assinado leva isso; no da
      AltStore a atualização pelo app nem aparece.
  python3 atualizacao.py enviar <pasta> <nome> <esquema> <arquivo.ipa> [endereço do ícone]
      Manda o IPA, o manifest e a página de instalação e, por último, o versao.json; confere pela internet e avisa: pelo
      push do próprio app, se ele tiver isso (AvisoPeloApp no Info.plist), ou no Bark.
"""
import datetime, html, json, os, plistlib, re, subprocess, sys, time, urllib.error, urllib.request, zipfile

AGENTE = "apps-iphone/1"
PEDACO = 64 * 1024 * 1024                    # a Cloudflare recusa pedidos acima de 100 MB: acima disto vai em pedaços


def secret():
    """(endereço de leitura, chave de envio, Bark). Esconde os três nos logs, que são públicos."""
    v = os.environ.get("APPS_ENVIO", "").strip().split("|")
    if len(v) != 4 or v[0] != "v1" or not v[1].startswith(("https://", "http://127.0.0.1:")):
        sys.exit("!!! o secret APPS_ENVIO está incompleto. No GT-SRV: python3 preparar-apps.py --ver")
    for x in (v[1], v[1].rsplit("/", 1)[1], v[2], v[2].rsplit("/", 1)[1], v[3], v[3].rsplit("/", 1)[-1]):
        if x and os.environ.get("GITHUB_ACTIONS"):
            print("::add-mask::" + x)
    sys.stdout.flush()
    return v[1], v[2], v[3]


def pedir(metodo, url, corpo=None, cab=None, tentativas=4):
    """(resposta, corpo). Tenta de novo quando a rede ou o servidor falham; um "não" (4xx) volta na hora."""
    for n in range(tentativas):
        r = urllib.request.Request(url, data=corpo, method=metodo, headers={"User-Agent": AGENTE, **(cab or {})})
        try:
            with urllib.request.urlopen(r, timeout=300) as resp:
                return resp, resp.read()
        except urllib.error.HTTPError as e:
            if e.code < 500 and e.code != 429 or n == tentativas - 1:
                return e, e.read()
        except (urllib.error.URLError, OSError) as e:
            if n == tentativas - 1:
                sys.exit(f"!!! {metodo} não chegou ao servidor: {getattr(e, 'reason', e)}")
        time.sleep(3 * (n + 1))


def recusado(resp, corpo, oque):
    sys.exit(f"!!! o servidor recusou {oque} ({resp.status}): " + corpo.decode(errors="replace")[:300].replace("\n", " "))


def mandar(url, envio, tipo, dados=None, arquivo=None):
    # no-store: o iPhone e a Cloudflare nunca guardam a versão velha
    cab = {"Referer": envio, "Content-Type": tipo, "Cache-Control": "no-store"}
    nome = url.rsplit("/", 1)[1]
    if arquivo and os.path.getsize(arquivo) > PEDACO:
        resp, corpo = pedir("POST", url + "?uploads=", b"", cab)
        marca = re.search(rb"<UploadId>([^<]+)</UploadId>", corpo)
        if resp.status != 200 or not marca:
            recusado(resp, corpo, nome)
        marca = marca[1].decode()
        partes = []
        with open(arquivo, "rb") as f:
            while bloco := f.read(PEDACO):
                n = len(partes) + 1
                resp, corpo = pedir("PUT", f"{url}?partNumber={n}&uploadId={marca}", bloco, {"Referer": envio, "Content-Type": tipo})
                if resp.status != 200:
                    recusado(resp, corpo, f"{nome}, pedaço {n}")
                partes.append((n, resp.headers["ETag"]))
        fim = "".join(f"<Part><PartNumber>{n}</PartNumber><ETag>{html.escape(e)}</ETag></Part>" for n, e in partes)
        resp, corpo = pedir("POST", f"{url}?uploadId={marca}", f"<CompleteMultipartUpload>{fim}</CompleteMultipartUpload>".encode(),
                            {"Referer": envio, "Content-Type": "application/xml"})
        if resp.status != 200 or b"<Error>" in corpo:
            recusado(resp, corpo, nome)
        return
    if arquivo:
        with open(arquivo, "rb") as f:
            dados = f.read()
    resp, corpo = pedir("PUT", url, dados, cab)
    if resp.status != 200:
        recusado(resp, corpo, nome)


def endereco(pasta, app):
    leitura, _, _ = secret()
    caminho = os.path.join(app, "Info.plist")
    with open(caminho, "rb") as f:
        info = plistlib.load(f)
    with open(os.path.join(app, info["CFBundleExecutable"]), "rb") as f:
        if b"itms-services" not in f.read():
            sys.exit("!!! o app foi compilado sem a atualização (falta LINK_ASSINADO nas condições do Swift)")
    info["AtualizacaoURL"] = f"{leitura}/{pasta}/"
    with open(caminho, "wb") as f:
        plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)
    print("o app já sabe onde procurar atualização")


def pagina(nome, versao, build, manifesto):
    n, m = html.escape(nome), html.escape(manifesto)
    return f"""<!doctype html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Instalar o {n}</title>
<style>
body{{margin:0;background:#1e1d1c;color:#f3f1ee;font:17px/1.5 -apple-system,system-ui,sans-serif;padding:36px 22px}}
main{{max-width:460px;margin:0 auto}}
h1{{font-size:28px;margin:0 0 6px}}
p{{color:#b3aea8;margin:12px 0}}
a.b{{display:block;text-align:center;background:#d97757;color:#fff;text-decoration:none;font-weight:600;padding:16px;border-radius:16px;margin:26px 0}}
</style>
</head>
<body>
<main>
<h1>{n}</h1>
<p>Versão {html.escape(versao)}, build {build}. Instala por cima do app que já está no iPhone e mantém os dados dele.</p>
<a class="b" href="itms-services://?action=download-manifest&amp;url={m}">Instalar</a>
<p>Feche o {n} antes de tocar no botão. Depois confirme em Instalar; o ícone na Tela de Início mostra o andamento.</p>
<p>Das próximas vezes o próprio app avisa e atualiza.</p>
</main>
</body>
</html>
"""


def pelo_app(url):
    """O próprio app avisa? Quem responde é o servidor dele: confere o versao.json no endereço que o app registrou e manda o
    push. Só o "ok" dele dispensa o Bark."""
    if not url:
        return False
    try:
        resp, corpo = pedir("POST", url, b"", {"Content-Type": "application/json"}, 3)
        r = json.loads(corpo) if resp.status == 200 else {"erro": f"o servidor respondeu {resp.status}"}
    except (SystemExit, ValueError):
        r = {"erro": "o servidor não respondeu"}
    if r.get("ok") is True:
        print(f"aviso pelo push do próprio app: {r.get('avisados', 0)} iPhone(s)")
        return True
    print(f"o push do app não avisou ({r.get('erro', 'sem motivo')}): vai pelo Bark")
    return False


def enviar(pasta, nome, esquema, ipa, icone=""):
    leitura, envio, bark = secret()
    base = f"{leitura}/{pasta}"
    with zipfile.ZipFile(ipa) as z:
        info = next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
        d = plistlib.loads(z.read(info))
    versao, build = d["CFBundleShortVersionString"], int(d["CFBundleVersion"])
    if d.get("AtualizacaoURL") != base + "/":
        sys.exit("!!! o IPA saiu sem o endereço de atualização: o app não saberia que há versão nova")
    tamanho = os.path.getsize(ipa)
    texto = subprocess.run(["git", "log", "-1", "--format=%s"], capture_output=True, text=True).stdout.strip()

    resp, corpo = pedir("GET", base + "/versao.json")
    primeira = resp.status != 200                      # o app que está no iPhone ainda não sabe se atualizar
    if not primeira and json.loads(corpo)["build"] > build:
        print(f"no servidor já está uma build mais nova ({json.loads(corpo)['build']}): esta não foi enviada")
        return

    print(f"{nome} {versao} build {build}, {tamanho / 1e6:.1f} MB")
    # bundle-version = a build, que muda sempre: a versão pode ficar igual, e o iPhone poderia achar que já tem esta
    manifesto = {"items": [{"assets": [{"kind": "software-package", "url": f"{base}/{pasta}.ipa"}],
                            "metadata": {"bundle-identifier": d["CFBundleIdentifier"], "bundle-version": str(build),
                                         "kind": "software", "title": nome}}]}
    mandar(f"{base}/{pasta}.ipa", envio, "application/octet-stream", arquivo=ipa)
    mandar(f"{base}/manifest.plist", envio, "text/xml", plistlib.dumps(manifesto))
    mandar(f"{base}/instalar.html", envio, "text/html; charset=utf-8", pagina(nome, versao, build, f"{base}/manifest.plist").encode())

    # pela internet, como o iPhone vai buscar; só depois disso o app fica sabendo
    resp, _ = pedir("HEAD", f"{base}/{pasta}.ipa")
    if resp.status != 200 or int(resp.headers.get("Content-Length") or 0) != tamanho:
        sys.exit(f"!!! o IPA não chegou inteiro ({resp.status}, {resp.headers.get('Content-Length')} de {tamanho} bytes)")
    novo = {"build": build, "versao": versao, "texto": texto, "bytes": tamanho,
            "quando": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
    mandar(f"{base}/versao.json", envio, "application/json", json.dumps(novo, ensure_ascii=False).encode())
    resp, corpo = pedir("GET", base + "/versao.json")
    if resp.status != 200 or json.loads(corpo) != novo:
        sys.exit(f"!!! o aviso de versão nova não ficou gravado ({resp.status})")
    print("no servidor e conferido")

    if not primeira and pelo_app(d.get("AvisoPeloApp")):
        return
    if not bark:
        print("sem o Bark no secret: ninguém é avisado")
        return
    if primeira:
        aviso = {"title": f"{nome}: instale por aqui", "url": f"{base}/instalar.html",
                 "body": f"Build {build} pronta. Só desta vez pelo Safari: da próxima em diante o próprio app avisa e atualiza."}
    else:
        aviso = {"title": f"{nome}: atualização pronta", "url": f"{esquema}://atualizar",
                 "body": f"Build {build}. {texto}\nToque para instalar."}
    aviso.update(group="Apps", level="active", **({"icon": icone} if icone else {}))
    resp, _ = pedir("POST", bark, json.dumps(aviso).encode(), {"Content-Type": "application/json; charset=utf-8"}, 2)
    print("aviso no Bark: " + ("enviado" if resp.status == 200 else f"não saiu ({resp.status})"))


if __name__ == "__main__":
    a = sys.argv[1:]
    if len(a) == 3 and a[0] == "endereco":
        endereco(*a[1:])
    elif len(a) in (5, 6) and a[0] == "enviar":
        enviar(*a[1:])
    else:
        sys.exit(__doc__)
