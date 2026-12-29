"""Servidor MCP do Retrouve: busca as fotos conversando com o Claude.

Privacidade: as ferramentas devolvem só TEXTO (data, pasta, arquivo, câmera, caminho, link
local). Nenhuma imagem é enviada ao Claude.
"""
import logging, subprocess, time, urllib.parse, urllib.request, warnings
from datetime import datetime
from pathlib import Path

from mcp.server.mcpserver import MCPServer

from . import busca
from .config import PORT

warnings.filterwarnings("ignore")
logging.getLogger("transformers").setLevel(logging.ERROR)

mcp = MCPServer("retrouve", instructions=(
    "Busca nas fotos e vídeos de fotografia do Thomaz (pasta ~/Pictures/Photos: basquete, futebol, igreja, "
    "retratos, street). A busca é semântica: descreva a cena em português, com o que aparece na foto "
    "(ex.: 'goleiro defendendo', 'pastor pregando com microfone'), não jargão. Para mostrar as fotos "
    "ao Thomaz, use abrir_no_retrouve; as ferramentas não devolvem imagens."))
URL = f"http://localhost:{PORT}"


def _fmt_exp(e):
    if not e:
        return None
    return f"{e} s" if e >= 1 else f"1/{round(1 / e)} s"


def _dur(s) -> str:
    s = round(s)
    return f"{s // 60}:{s % 60:02d}"


def _line(it: dict) -> str:
    when = datetime.fromisoformat(it["taken_at"]).strftime("%d/%m/%Y %H:%M") if it.get("taken_at") else "sem data"
    bits = [f"#{it['id']}", when, f"{it['folder']}/{it['filename']}"]
    if it.get("duration"):
        bits.append(f"vídeo de {_dur(it['duration'])}")
    if it.get("camera"):
        bits.append(it["camera"])
    if it.get("score") is not None:
        bits.append(f"semelhança {it['score']:.3f}")
    bits.append(f"{URL}/?foto={it['id']}")
    return " · ".join(bits)


@mcp.tool()
def buscar_fotos(descricao: str, pasta: str | None = None, ano: int | None = None, limite: int = 10) -> str:
    """Busca fotos e vídeos pela descrição da cena (texto livre em português).

    descricao: o que aparece na foto, ex. 'jogador enterrando a bola na cesta'.
    pasta: opcional, ex. 'basquete', 'futebol', 'igreja', 'retratos', 'street', 'destaques'.
    ano: opcional, ex. 2026.
    limite: quantas fotos devolver (padrão 10, máx. 50).
    """
    r = busca.search(descricao, busca.resolve_folder(pasta), ano, 0, max(1, min(limite, 50)))
    if not r["items"]:
        return "Nenhuma foto encontrada. Tente descrever a cena de outro jeito ou tirar os filtros."
    head = f"{r['total']} fotos parecidas com \"{descricao}\"; as {len(r['items'])} mais próximas:"
    return "\n".join([head, *map(_line, r["items"])])


@mcp.tool()
def fotos_parecidas(foto_id: int, limite: int = 10) -> str:
    """Fotos visualmente parecidas com a foto de id foto_id (rajadas, mesma cena, versões editadas)."""
    r = busca.similar(foto_id, max(1, min(limite, 50)))
    if not r["items"]:
        return f"Não achei a foto #{foto_id} no índice."
    return "\n".join([f"Parecidas com #{foto_id}:", *map(_line, r["items"])])


@mcp.tool()
def detalhes_da_foto(foto_id: int) -> str:
    """Todos os dados de uma foto: data, pasta, câmera, lente, ajustes, tamanho, tags, caminho no Mac."""
    d = busca.detail(foto_id, keep_path=True)
    if not d:
        return f"Não achei a foto #{foto_id}."
    ajustes = " · ".join(x for x in [d["iso"] and f"ISO {d['iso']}", d["fnumber"] and f"f/{d['fnumber']}",
                                     _fmt_exp(d["exposure"]), d["focal"] and f"{round(d['focal'])} mm"] if x)
    linhas = [
        _line(d),
        f"Caminho: {d['path']}",
        f"Câmera: {d['camera'] or '—'} · Lente: {d['lens'] or '—'}",
        f"Ajustes: {ajustes or '—'}",
        f"Tamanho: {d['width']}×{d['height']} px, {d['size'] / 1e6:.1f} MB, .{d['ext']}",
        f"Rostos detectados: {d['faces'] or 0}",
        f"Tags (Apple Vision): {', '.join(d['tags']) or '—'}",
    ]
    if d["lat"] is not None:
        linhas.append(f"GPS: {d['lat']:.5f}, {d['lon']:.5f}")
    if d["copies"]:
        linhas.append(f"Cópia idêntica em: {', '.join(d['copies'])}")
    return "\n".join(linhas)


@mcp.tool()
def resumo_da_biblioteca() -> str:
    """Quantas fotos há, por pasta e por ano."""
    m = busca.meta()
    pastas = ", ".join(f"{f['folder']} ({f['n']})" for f in m["folders"])
    anos = ", ".join(f"{y['y']} ({y['n']})" for y in m["years"])
    return f"{m['total']} fotos indexadas.\nPastas: {pastas}\nAnos: {anos}"


@mcp.tool()
def mostrar_no_finder(foto_id: int) -> str:
    """Abre o Finder com a foto selecionada (não move nem altera nada)."""
    p = busca.path_of(foto_id)
    if not p:
        return f"Não achei a foto #{foto_id}."
    subprocess.run(["open", "-R", p])
    return f"Finder aberto em {p}"


def _ensure_ui() -> bool:
    def up():
        try:
            return urllib.request.urlopen(URL, timeout=1).status == 200
        except Exception:
            return False
    if up():
        return True
    root = Path(__file__).resolve().parents[2]
    log = Path.home() / "Library/Logs/Retrouve/serve.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    subprocess.Popen(["uv", "run", "retrouve", "serve", "--fechar-apos", "45"], cwd=root,
                     stdout=open(log, "a"), stderr=subprocess.STDOUT, start_new_session=True)
    for _ in range(40):
        time.sleep(0.5)
        if up():
            return True
    return False


@mcp.tool()
def abrir_no_retrouve(descricao: str | None = None, foto_id: int | None = None) -> str:
    """Abre o app Retrouve no Mac do Thomaz, já com a busca feita ou com uma foto aberta."""
    q = {}
    if descricao:
        q["q"] = descricao
    if foto_id:
        q["foto"] = str(foto_id)
    if (Path.home() / "Applications/Retrouve.app").exists():
        # app nativo: ele mesmo liga o motor de busca
        url = "retrouve://abrir" + ("?" + urllib.parse.urlencode(q) if q else "")
        subprocess.run(["open", url])
        return f"Aberto no app: {url}"
    if not _ensure_ui():
        return "Não consegui ligar a interface do Retrouve."
    url = URL + ("/?" + urllib.parse.urlencode(q) if q else "/")
    subprocess.run(["open", url])
    return f"Aberto no navegador: {url}"


def run():
    mcp.run()
