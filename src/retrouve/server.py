"""Servidor local da interface (só em 127.0.0.1). Lê o índice; nunca altera as fotos."""
import io, json, os, subprocess, threading, time, warnings, logging
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import urlparse, parse_qs

import numpy as np

from . import db, model
from .config import THUMBS, PORT, RAW_EXTENSIONS

warnings.filterwarnings("ignore")
logging.getLogger("transformers").setLevel(logging.ERROR)
UI = Path(__file__).parent / "ui" / "index.html"
con = db.connect()
lock = threading.RLock()  # SQLite e o modelo (MPS) são usados por uma thread de cada vez
_cache = {"n": -1, "ids": np.zeros(0, int), "V": np.zeros((0, 768), np.float32)}

FIELDS = "id, folder, filename, width, height, taken_at, camera, lens, iso, fnumber, exposure, focal, lat, lon, faces, path"


def vectors():
    with lock:
        n = con.execute("select count(*) from embeddings").fetchone()[0]
        if n != _cache["n"]:
            rows = con.execute("select photo_id, vec from embeddings").fetchall()
            _cache["ids"] = np.array([r[0] for r in rows], int)
            _cache["V"] = (np.stack([np.frombuffer(r[1], np.float16) for r in rows]).astype(np.float32)
                           if rows else np.zeros((0, 768), np.float32))
            _cache["n"] = n
        return _cache["ids"], _cache["V"]


def row(r) -> dict:
    d = dict(r)
    d.pop("path", None)
    return d


def filtered_ids(folder: str | None, year: str | None) -> set[int]:
    sql, args = "select id from photos where dup_of is null", []
    if folder:
        sql += " and folder=?"; args.append(folder)
    if year:
        sql += " and substr(taken_at,1,4)=?"; args.append(year)
    return {r[0] for r in con.execute(sql, args)}


def search(q, folder, year, offset, limit):
    allowed = filtered_ids(folder, year)
    if not q:
        ph = ",".join("?" * len(allowed)) or "null"
        rows = con.execute(f"select {FIELDS} from photos where id in ({ph}) order by taken_at desc "
                           f"limit ? offset ?", [*allowed, limit, offset]).fetchall()
        return {"total": len(allowed), "items": [row(r) for r in rows]}
    ids, V = vectors()
    mask = np.array([i in allowed for i in ids], bool)
    ids, V = ids[mask], V[mask]
    if not len(ids):
        return {"total": 0, "items": []}
    s = V @ model.embed_text([q])[0]
    order = np.argsort(-s)
    keep = order[s[order] >= max(s[order[0]] * 0.62, 0.02)][:300]
    page = keep[offset:offset + limit]
    by_id = {r["id"]: r for r in con.execute(
        f"select {FIELDS} from photos where id in ({','.join('?' * len(page)) or 'null'})",
        [int(ids[k]) for k in page])}
    items = [dict(row(by_id[int(ids[k])]), score=round(float(s[k]), 3)) for k in page if int(ids[k]) in by_id]
    return {"total": len(keep), "items": items}


def similar(pid: int, limit=60):
    ids, V = vectors()
    hit = np.where(ids == pid)[0]
    if not len(hit):
        return {"total": 0, "items": []}
    s = V @ V[hit[0]]
    order = [k for k in np.argsort(-s) if ids[k] != pid][:limit]
    allowed = filtered_ids(None, None)
    rows = {r["id"]: r for r in con.execute(f"select {FIELDS} from photos")}
    items = [dict(row(rows[int(ids[k])]), score=round(float(s[k]), 3)) for k in order
             if int(ids[k]) in allowed]
    return {"total": len(items), "items": items}


def meta():
    folders = con.execute("select folder, count(*) n from photos where dup_of is null group by folder order by folder").fetchall()
    years = con.execute("select substr(taken_at,1,4) y, count(*) n from photos where dup_of is null group by y order by y desc").fetchall()
    total = con.execute("select count(*) from photos where dup_of is null").fetchone()[0]
    dups = con.execute("select count(*) from photos where dup_of is not null").fetchone()[0]
    return {"total": total, "duplicates": dups, "folders": [dict(r) for r in folders], "years": [dict(r) for r in years]}


def detail(pid: int):
    r = con.execute(f"select {FIELDS}, size, dup_of from photos where id=?", (pid,)).fetchone()
    if not r:
        return None
    d = row(r)
    d["ext"] = Path(r["path"]).suffix.lower().lstrip(".")
    d["tags"] = [t[0] for t in con.execute(
        "select label from tags where photo_id=? order by conf desc", (pid,))]
    d["copies"] = [x[0] for x in con.execute(
        "select folder||'/'||filename from photos where sha1=(select sha1 from photos where id=?) and id<>?", (pid, pid))]
    return d


def full_image(pid: int) -> tuple[bytes, str] | None:
    r = con.execute("select path from photos where id=?", (pid,)).fetchone()
    if not r:
        return None
    p = Path(r[0])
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
            r = con.execute("select path from photos where id=?", (int(parts[2]),)).fetchone()
            if r:
                subprocess.run(["open", "-R", r[0]])  # só mostra no Finder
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
