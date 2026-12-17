"""Servidor local da interface (só em 127.0.0.1). Lê o índice; nunca altera as fotos."""
import io, json, os, subprocess, threading, time, warnings, logging
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import urlparse, parse_qs

from . import model
from .busca import vectors, lock, search, similar, meta, detail, path_of, rediscover
from .config import THUMBS, PORT, RAW_EXTENSIONS

warnings.filterwarnings("ignore")
logging.getLogger("transformers").setLevel(logging.ERROR)
UI = Path(__file__).parent / "ui" / "index.html"


def full_image(pid: int) -> tuple[bytes, str] | None:
    path = path_of(pid)
    if not path:
        return None
    p = Path(path)
    ext = p.suffix.lower()
    if ext in (".jpg", ".jpeg", ".png"):
        return p.read_bytes(), "image/png" if ext == ".png" else "image/jpeg"
    # RAW, HEIC, TIFF: converte para JPEG só na memória (o original não é tocado).
    from .indexer import open_image, read_exif
    img = open_image(p, read_exif([p]).get(str(p), {})).convert("RGB")
    img.thumbnail((2560, 2560))
    buf = io.BytesIO(); img.save(buf, "JPEG", quality=90)
    return buf.getvalue(), "image/jpeg"


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, body: bytes, ctype: str, code=200, cache=False):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        if cache:
            self.send_header("Cache-Control", "max-age=86400")
        self.end_headers()
        self.wfile.write(body)

    def json(self, obj, code=200):
        self.send(json.dumps(obj, ensure_ascii=False).encode(), "application/json; charset=utf-8", code)

    def do_GET(self):
        global last_hit
        last_hit = time.time()
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        parts = u.path.strip("/").split("/")
        try:
            if u.path == "/":
                return self.send(UI.read_bytes(), "text/html; charset=utf-8")
            if parts[0] == "thumb":
                f = THUMBS / f"{int(parts[1].split('.')[0])}.jpg"
                return self.send(f.read_bytes(), "image/jpeg", cache=True) if f.exists() else self.json({}, 404)
            if parts[0] == "fonts" and len(parts) == 2:
                f = UI.parent / "fonts" / Path(parts[1]).name
                ctype = "text/css" if f.suffix == ".css" else "font/woff2"
                return self.send(f.read_bytes(), ctype, cache=True) if f.exists() else self.json({}, 404)
            if parts[0] in ("full", "api"):
                with lock:
                    return self.route(u, q, parts)
            self.json({"erro": "não encontrado"}, 404)
        except Exception as ex:
            self.json({"erro": str(ex)}, 500)

    def route(self, u, q, parts):
        if parts[0] == "full":
            res = full_image(int(parts[1]))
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
        parts = urlparse(self.path).path.strip("/").split("/")
        if parts[:2] == ["api", "reveal"]:
            path = path_of(int(parts[2]))
            if path:
                subprocess.run(["open", "-R", path])  # só mostra no Finder
                return self.json({"ok": True})
        self.json({"erro": "não encontrado"}, 404)


last_hit = time.time()


def serve(idle_minutes: int | None = None):
    print("Carregando o modelo de busca…", flush=True)
    model.load(); vectors()
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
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
