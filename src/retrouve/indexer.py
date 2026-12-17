"""Indexa a biblioteca. Só LÊ as fotos originais; tudo que escreve fica em DATA.

Retoma de onde parou: arquivo já indexado com mesmo tamanho e data é pulado.
"""
import hashlib, io, json, random, subprocess, sys, time, unicodedata
from datetime import datetime
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps
import pillow_heif

from . import db, model, vision
from .config import LIBRARY, EXCLUDE_DIRS, EXTENSIONS, RAW_EXTENSIONS, THUMBS, THUMB_SIZE

pillow_heif.register_heif_opener()
BATCH = 16
EXIF_TAGS = ["-DateTimeOriginal", "-CreateDate", "-Model", "-LensModel", "-ISO", "-FNumber",
             "-ExposureTime", "-FocalLength", "-GPSLatitude", "-GPSLongitude",
             "-ImageWidth", "-ImageHeight", "-Orientation"]
ROTATE = {3: Image.Transpose.ROTATE_180, 6: Image.Transpose.ROTATE_270, 8: Image.Transpose.ROTATE_90}


def nfc(s: str) -> str:
    # O macOS grava nomes com acento decompostos (NFD); normaliza para comparar e exibir.
    return unicodedata.normalize("NFC", s)


def find_files() -> list[Path]:
    out = []
    for p in LIBRARY.rglob("*"):
        rel = p.relative_to(LIBRARY)
        if any(part.startswith(".") for part in rel.parts) or nfc(rel.parts[0]) in EXCLUDE_DIRS:
            continue
        if p.is_file() and p.suffix.lower() in EXTENSIONS:
            out.append(p)
    return sorted(out)


def read_exif(paths: list[Path]) -> dict[str, dict]:
    r = subprocess.run(["exiftool", "-j", "-n", "-q", *EXIF_TAGS, *map(str, paths)],
                       capture_output=True, text=True)
    try:
        return {d["SourceFile"]: d for d in json.loads(r.stdout or "[]")}
    except json.JSONDecodeError:
        return {}


def parse_date(v) -> str | None:
    if not v or not isinstance(v, str):
        return None
    try:
        return datetime.strptime(v[:19], "%Y:%m:%d %H:%M:%S").isoformat()
    except ValueError:
        return None


def open_image(p: Path, exif: dict) -> Image.Image:
    if p.suffix.lower() in RAW_EXTENSIONS:
        # RAW: usa a prévia JPEG embutida no arquivo (não revela o RAW).
        for tag in ("-JpgFromRaw", "-PreviewImage"):
            data = subprocess.run(["exiftool", "-b", tag, str(p)], capture_output=True).stdout
            if data:
                img = Image.open(io.BytesIO(data))
                img.load()
                rot = ROTATE.get(exif.get("Orientation"))
                return img.transpose(rot) if rot else img
        raise ValueError("RAW sem prévia embutida")
    img = Image.open(p)
    img.load()
    return ImageOps.exif_transpose(img)


def sha1(p: Path) -> str:
    h = hashlib.sha1()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def index(sample: int | None = None, limit: int | None = None) -> None:
    con = db.connect()
    files = find_files()
    present = {str(p) for p in files}

    # Tira do índice (não do disco!) o que sumiu da biblioteca.
    for row in con.execute("select id, path from photos").fetchall():
        if row["path"] not in present and sample is None and limit is None:
            con.execute("delete from photos where id=?", (row["id"],))
            con.execute("delete from tags where photo_id=?", (row["id"],))
            con.execute("delete from embeddings where photo_id=?", (row["id"],))
            (THUMBS / f"{row['id']}.jpg").unlink(missing_ok=True)
    con.commit()

    known = {r["path"]: (r["size"], r["mtime"]) for r in con.execute(
        "select p.path, p.size, p.mtime from photos p join embeddings e on e.photo_id=p.id")}
    todo = [p for p in files
            if known.get(str(p)) != (p.stat().st_size, p.stat().st_mtime)]
    if sample:
        random.seed(42)
        todo = random.sample(todo, min(sample, len(todo)))
    if limit:
        todo = todo[:limit]

    print(f"Biblioteca: {len(files)} arquivos · já indexados: {len(files) - len([p for p in files if known.get(str(p)) != (p.stat().st_size, p.stat().st_mtime)])} · a fazer agora: {len(todo)}")
    if not todo:
        return
    model.load()
    t0, done, errors = time.time(), 0, 0
    for i in range(0, len(todo), BATCH):
        batch = todo[i:i + BATCH]
        exifs = read_exif(batch)
        thumbs, ids = [], []
        for p in batch:
            e = exifs.get(str(p), {})
            try:
                img = open_image(p, e).convert("RGB")
            except Exception as ex:  # arquivo corrompido ou formato estranho: pula e segue
                errors += 1
                print(f"  ! não consegui abrir {p.name}: {ex}", file=sys.stderr)
                continue
            st = p.stat()
            rel = p.relative_to(LIBRARY)
            row = dict(
                path=str(p), folder=nfc(rel.parts[0]) if len(rel.parts) > 1 else "", filename=nfc(p.name),
                size=st.st_size, mtime=st.st_mtime, sha1=sha1(p),
                width=img.width, height=img.height,
                taken_at=parse_date(e.get("DateTimeOriginal")) or parse_date(e.get("CreateDate"))
                         or datetime.fromtimestamp(st.st_mtime).isoformat(timespec="seconds"),
                camera=e.get("Model"), lens=e.get("LensModel"), iso=e.get("ISO"),
                fnumber=e.get("FNumber"), exposure=e.get("ExposureTime"), focal=e.get("FocalLength"),
                lat=e.get("GPSLatitude"), lon=e.get("GPSLongitude"),
                indexed_at=datetime.now().isoformat(timespec="seconds"))
            cols = ", ".join(row)
            con.execute(f"insert into photos ({cols}) values ({', '.join('?' * len(row))}) "
                        f"on conflict(path) do update set {', '.join(f'{k}=excluded.{k}' for k in row)}",
                        list(row.values()))
            pid = con.execute("select id from photos where path=?", (str(p),)).fetchone()[0]
            dup = con.execute("select min(id) from photos where sha1=? and id<>?", (row["sha1"], pid)).fetchone()[0]
            con.execute("update photos set dup_of=? where id=?", (dup, pid))

            thumb = img.copy()
            thumb.thumbnail((THUMB_SIZE, THUMB_SIZE), Image.Resampling.LANCZOS)
            tpath = THUMBS / f"{pid}.jpg"
            thumb.save(tpath, "JPEG", quality=82)
            tags, faces = vision.analyze(str(tpath))
            con.execute("delete from tags where photo_id=?", (pid,))
            con.executemany("insert into tags values (?,?,?)", [(pid, l, c) for l, c in tags])
            con.execute("update photos set faces=? where id=?", (faces, pid))
            thumbs.append(thumb)
            ids.append(pid)
        if thumbs:
            vecs = model.embed_images(thumbs).astype(np.float16)
            con.executemany("insert or replace into embeddings values (?,?)",
                            [(pid, v.tobytes()) for pid, v in zip(ids, vecs)])
        con.commit()  # cada lote salvo: pode interromper a qualquer momento
        done += len(ids)
        rate = done / (time.time() - t0)
        left = (len(todo) - i - len(batch)) / rate if rate else 0
        print(f"  {min(i + BATCH, len(todo))}/{len(todo)} · {rate:.1f} fotos/s · faltam ~{left/60:.0f} min", flush=True)
    print(f"Pronto: {done} indexadas, {errors} com erro, em {(time.time() - t0)/60:.1f} min.")
