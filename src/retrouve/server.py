"""Servidor local da interface (só em 127.0.0.1). Lê o índice; nunca altera as fotos.
Para usar de fora (iPhone, outro PC), o Tailscale repassa a porta só para os aparelhos do Thomaz: ver README."""
import io, json, os, re, subprocess, threading, time, warnings, logging
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import urlparse, parse_qs

from . import model, video
from .busca import vectors, lock, search, similar, meta, detail, path_of, rediscover, invalidate, set_tags
from .config import THUMBS, PORT, RAW_EXTENSIONS

warnings.filterwarnings("ignore")
logging.getLogger("transformers").setLevel(logging.ERROR)
UI = Path(__file__).parent / "ui" / "index.html"
TYPES = {".css": "text/css", ".woff2": "font/woff2", ".ttf": "font/ttf", ".jpg": "image/jpeg", ".png": "image/png",
         ".json": "application/json; charset=utf-8"}
MANIFEST = {
    "name": "Retrouve", "short_name": "Retrouve", "lang": "pt-BR", "start_url": "/", "scope": "/",
    "display": "standalone", "background_color": "#E9E3D6", "theme_color": "#E9E3D6",
    "icons": [{"src": "/img/icone-192.png", "sizes": "192x192", "type": "image/png"},
              {"src": "/img/icone-512.png", "sizes": "512x512", "type": "image/png"}],
}


def full_image(pid: int, max_side: int | None = None) -> tuple[bytes, str] | None:
    """Foto inteira para ver no app. Com max_side, uma versão menor feita só na memória
    (para a grade com zoom: mais nítida que a miniatura, mais leve que o original)."""
    path = path_of(pid)
    if not path:
        return None
    p = Path(path)
    if video.is_video(p):   # vídeo: a capa
        f = video.poster_path(pid)
        return (f.read_bytes(), "image/jpeg") if f.exists() else None
    ext = p.suffix.lower()
    if ext in (".jpg", ".jpeg", ".png") and not max_side:
        return p.read_bytes(), "image/png" if ext == ".png" else "image/jpeg"
    if ext in (".jpg", ".jpeg", ".png"):
        from PIL import Image, ImageOps
        img = Image.open(p)
        img.draft("RGB", (max_side, max_side))   # o JPEG já abre reduzido (rápido)
        img = ImageOps.exif_transpose(img).convert("RGB")
        img.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
        buf = io.BytesIO(); img.save(buf, "JPEG", quality=88)
        return buf.getvalue(), "image/jpeg"
    # RAW, HEIC, TIFF: converte para JPEG só na memória (o original não é tocado).
    from .indexer import open_image, read_exif
    img = open_image(p, read_exif([p]).get(str(p), {})).convert("RGB")
    img.thumbnail((max_side or 2560, max_side or 2560))
    buf = io.BytesIO(); img.save(buf, "JPEG", quality=90)
    return buf.getvalue(), "image/jpeg"


def endereco_proprio(valor: str) -> bool:
    """Só a própria interface pode mandar pedido: este Mac ou o endereço do Tailscale.
    Sem isto, qualquer página aberta no navegador conseguiria falar com o motor."""
    if not valor:
        return False
    nome = valor.split("//")[-1].split("/")[0].split(":")[0].lower()
    return nome in ("localhost", "127.0.0.1", "[::1]", "::1") or nome.endswith(".ts.net")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def pedido_legitimo(self, escrita: bool) -> bool:
        """Barra pedido vindo de outro site (e nome de domínio apontado para cá)."""
        if not endereco_proprio(self.headers.get("Host", "")):
            return False
        origem = self.headers.get("Origin")
        if origem and not endereco_proprio(origem):
            return False
        if escrita:
            # Exigir JSON obriga o navegador a pedir licença antes (que não damos):
            # é o que impede um site qualquer de mandar comando sem a gente ver.
            if not (self.headers.get("Content-Type") or "").startswith("application/json"):
                return False
            if not origem and self.headers.get("Sec-Fetch-Site", "same-origin") != "same-origin":
                return False
        return True

    def responder_erro(self, ex: Exception):
        """Erro vira resposta, nunca conexão cortada. Detalhe fica no log, não na tela."""
        if isinstance(ex, (ValueError, TypeError)):
            return self.json({"erro": "pedido inválido"}, 400)
        if isinstance(ex, (IndexError, KeyError, FileNotFoundError)):
            return self.json({"erro": "não encontrado"}, 404)
        print(f"[erro] {self.command} {self.path}: {type(ex).__name__}: {ex}", flush=True)
        return self.json({"erro": "erro interno"}, 500)

    def send(self, body: bytes, ctype: str, code=200, cache=False):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        if cache:
            self.send_header("Cache-Control", "max-age=86400")
        self.end_headers()
        self.wfile.write(body)

    def send_video(self, pid: int, original: bool):
        """Entrega o vídeo em pedaços (Range), como o player pede para tocar e pular. Fora da trava da busca."""
        path = path_of(pid)
        if not path or not video.is_video(path):
            return self.json({"erro": "não encontrado"}, 404)
        copy = video.copy_path(pid)
        f = copy if copy.exists() and not original else Path(path)
        size = f.stat().st_size
        a, b, code = 0, size - 1, 200
        m = re.fullmatch(r"bytes=(\d*)-(\d*)", (self.headers.get("Range") or "").strip())
        if m and (m[1] or m[2]):
            if m[1]:
                a, b = int(m[1]), min(int(m[2]) if m[2] else b, b)
            else:
                a = max(0, size - int(m[2]))   # só o final do arquivo
            code = 206
        with open(f, "rb") as src:
            self.close_connection = True
            if code == 206 and (a >= size or a > b):
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.send_header("Content-Length", "0")
                return self.end_headers()
            self.send_response(code)
            self.send_header("Content-Type", video.TYPES.get(f.suffix.lower(), "application/octet-stream"))
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(b - a + 1))
            if code == 206:
                self.send_header("Content-Range", f"bytes {a}-{b}/{size}")
            self.end_headers()
            src.seek(a)
            left = b - a + 1
            try:
                while left > 0 and (chunk := src.read(min(1 << 18, left))):
                    self.wfile.write(chunk)
                    left -= len(chunk)
            except (BrokenPipeError, ConnectionResetError):
                pass   # o player fechou ou pulou para outro ponto

    def json(self, obj, code=200):
        self.send(json.dumps(obj, ensure_ascii=False).encode(), "application/json; charset=utf-8", code)

    def do_GET(self):
        global last_hit
        last_hit = time.time()
        if not self.pedido_legitimo(escrita=False):
            return self.json({"erro": "pedido de fora"}, 403)
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        parts = u.path.strip("/").split("/")
        try:
            if u.path == "/":
                return self.send(UI.read_bytes(), "text/html; charset=utf-8")
            if parts[0] == "thumb":
                f = THUMBS / f"{int(parts[1].split('.')[0])}.jpg"
                return self.send(f.read_bytes(), "image/jpeg", cache=True) if f.exists() else self.json({}, 404)
            if u.path == "/manifest.webmanifest":
                return self.send(json.dumps(MANIFEST).encode(), "application/manifest+json")
            if parts[0] in ("fonts", "img") and len(parts) == 2:
                f = UI.parent / parts[0] / Path(parts[1]).name
                if not f.is_file() or f.suffix not in TYPES:
                    return self.json({}, 404)
                return self.send(f.read_bytes(), TYPES[f.suffix], cache=f.suffix not in (".css", ".json"))
            if u.path == "/api/reindex":
                return self.json(reindex_state)
            if parts[0] == "video" and len(parts) == 2:
                return self.send_video(int(parts[1].split(".")[0]), "original" in q)
            if parts[0] in ("full", "api"):
                with lock:
                    return self.route(u, q, parts)
            self.json({"erro": "não encontrado"}, 404)
        except Exception as ex:
            self.responder_erro(ex)

    def route(self, u, q, parts):
        if parts[0] == "full":
            m = q.get("max")
            res = full_image(int(parts[1]), max(320, min(int(m), 4000)) if m and m.isdigit() else None)
            return self.send(*res, cache=True) if res else self.json({}, 404)
        if u.path == "/api/rediscover":
            return self.json(rediscover(q.get("skip")))
        if u.path == "/api/meta":
            return self.json(meta())
        if u.path == "/api/search":
            return self.json(search(q.get("q", "").strip(), q.get("folder"), q.get("year"),
                                    int(q.get("offset", 0)), min(int(q.get("limit", 120)), 300)))
        if parts[:2] == ["api", "photo"]:
            d = detail(int(parts[2]))
            return self.json(d) if d else self.json({}, 404)
        if parts[:2] == ["api", "similar"]:
            return self.json(similar(int(parts[2])))
        self.json({"erro": "não encontrado"}, 404)

    def do_POST(self):
        global last_hit
        last_hit = time.time()
        if not self.pedido_legitimo(escrita=True):
            return self.json({"erro": "pedido de fora"}, 403)
        try:
            self.rota_post(urlparse(self.path).path.strip("/").split("/"))
        except Exception as ex:
            self.responder_erro(ex)

    def rota_post(self, parts):
        if parts[:2] == ["api", "reindex"]:
            start_reindex()
            return self.json(reindex_state)
        if len(parts) == 4 and parts[:2] == ["api", "photo"] and parts[3] == "tags":
            # corrigir as tags de uma foto (só o índice muda; a foto não é tocada)
            n = int(self.headers.get("Content-Length") or 0)
            try:
                body = json.loads(self.rfile.read(n) or b"{}")
                tags = set_tags(int(parts[2]), list(body.get("tags") or []))
            except (KeyError, ValueError, TypeError):
                return self.json({"erro": "foto ou tags inválidas"}, 400)
            return self.json({"ok": True, "tags": tags})
        if len(parts) == 3 and parts[:2] == ["api", "reveal"]:
            path = path_of(int(parts[2]))
            if path:
                subprocess.run(["open", "-R", path])  # só mostra no Finder
                return self.json({"ok": True})
            return self.json({"erro": "foto não encontrada"}, 404)
        self.json({"erro": "não encontrado"}, 404)


last_hit = time.time()
reindex_state = {"fase": "parado"}


def estado(novo: dict):
    """Troca o estado de uma vez só. Em dois passos (limpar e depois preencher), quem
    perguntasse no meio recebia vazio e a tela dizia que o motor tinha parado."""
    global reindex_state
    reindex_state = dict(novo)


def start_reindex():
    """Botão "Atualizar": relê a pasta Photos em segundo plano. Só mexe no índice, nunca nas fotos."""
    if reindex_state.get("fase") in ("procurando", "indexando"):
        return
    estado({"fase": "procurando"})

    def run():
        from .indexer import index
        def progress(r):
            global last_hit
            last_hit = time.time()  # não fecha por inatividade no meio da atualização
            estado(r)
        try:
            index(progress=progress, model_lock=lock)
        except Exception as ex:
            estado({"fase": "erro", "erro": str(ex)})
        finally:
            invalidate()
    threading.Thread(target=run, daemon=True).start()


def serve(idle_minutes: int | None = None):
    # Abre a porta antes de carregar o modelo: se já houver um motor nela, sai na hora (sem gastar memória à toa).
    try:
        srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    except OSError:
        print(f"A porta {PORT} já está em uso (o Retrouve já está ligado).", flush=True)
        raise SystemExit(1)
    print("Carregando o modelo de busca…", flush=True)
    model.load(); vectors()
    if idle_minutes:
        # Fecha sozinho depois de um tempo sem uso, para não ocupar memória à toa.
        def watchdog():
            while time.time() - last_hit < idle_minutes * 60:
                time.sleep(30)
            print("Sem uso há um tempo: fechando.", flush=True)
            os._exit(0)
        threading.Thread(target=watchdog, daemon=True).start()
    print(f"Retrouve aberto em http://localhost:{PORT}  (Ctrl+C para fechar)", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
