"""Indexa a biblioteca. Só LÊ as fotos originais; tudo que escreve fica em DATA.

Retoma de onde parou: arquivo já indexado com mesmo tamanho e data é pulado.
"""
import hashlib, io, json, random, subprocess, sys, time, unicodedata
from datetime import datetime
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps
import pillow_heif

from . import db, model, video, vision
from .config import LIBRARY, EXCLUDE_DIRS, EXTENSIONS, RAW_EXTENSIONS, VIDEO_EXTENSIONS, THUMBS, THUMB_SIZE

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
        if p.is_file() and p.suffix.lower() in EXTENSIONS | VIDEO_EXTENSIONS:
            out.append(p)
    return sorted(out)


def read_exif(paths: list[Path]) -> dict[str, dict]:
    r = subprocess.run(["exiftool", "-j", "-n", "-q", *EXIF_TAGS, *map(str, paths)],
                       capture_output=True, text=True)
    try:
        return {d["SourceFile"]: d for d in json.loads(r.stdout or "[]")}
    except json.JSONDecodeError:
        return {}


def read_video_exif(p: Path) -> dict:
    # Em MOV/MP4, CreateDate é gravada em UTC: a opção abaixo converte para o horário daqui.
    # CreationDate (iPhone) e DateTimeOriginal (câmeras) já vêm no horário local.
    r = subprocess.run(["exiftool", "-j", "-n", "-q", "-api", "QuickTimeUTC=1", "-CreationDate", *EXIF_TAGS, str(p)],
                       capture_output=True, text=True)
    try:
        return (json.loads(r.stdout or "[]") or [{}])[0]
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


def save_row(con, p: Path, e: dict, width: int, height: int, duration: float | None = None) -> int:
    """Grava (ou atualiza) a linha do arquivo no índice e devolve o id."""
    st = p.stat()
    rel = p.relative_to(LIBRARY)
    row = dict(
        path=str(p), folder=nfc(rel.parts[0]) if len(rel.parts) > 1 else "", filename=nfc(p.name),
        size=st.st_size, mtime=st.st_mtime, sha1=sha1(p),
        width=width, height=height, duration=duration,
        taken_at=parse_date(e.get("DateTimeOriginal")) or parse_date(e.get("CreationDate")) or parse_date(e.get("CreateDate"))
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
    return pid


def save_thumb(con, pid: int, img: Image.Image) -> Image.Image:
    """Miniatura, tags e rostos."""
    thumb = img.copy()
    thumb.thumbnail((THUMB_SIZE, THUMB_SIZE), Image.Resampling.LANCZOS)
    tpath = THUMBS / f"{pid}.jpg"
    thumb.save(tpath, "JPEG", quality=82)
    tags, faces = vision.analyze(str(tpath))
    # tags corrigidas à mão pelo Thomaz ficam como estão
    if not con.execute("select 1 from tags_edited where photo_id=?", (pid,)).fetchone():
        con.execute("delete from tags where photo_id=?", (pid,))
        con.executemany("insert into tags values (?,?,?)", [(pid, l, c) for l, c in tags])
    con.execute("update photos set faces=? where id=?", (faces, pid))
    return thumb


def index_video(con, p: Path, embed) -> None:
    """Lê vários momentos do vídeo. A capa é o momento mais parecido com o conjunto."""
    info = video.probe(p)
    shots = [(t, img) for t in video.moments(info["duration"]) if (img := video.frame(p, t))]
    if not shots:
        raise ValueError("nenhum quadro legível")
    small = []
    for _, img in shots:
        s = img.copy()
        s.thumbnail((THUMB_SIZE, THUMB_SIZE), Image.Resampling.LANCZOS)
        small.append(s)
    vecs = embed(small)
    mean = vecs.mean(axis=0)
    mean /= np.linalg.norm(mean) or 1
    cover = shots[int(np.argmax(vecs @ mean))][1]
    # a conversão pode demorar: fica pronta antes de abrir a gravação no índice
    copy = None
    if video.needs_copy(p, info["codec"]):
        copy = video.VIDEOS / f"nova-{hashlib.sha1(str(p).encode()).hexdigest()}.mp4"
        video.make_copy(p, copy)
    pid = save_row(con, p, read_video_exif(p), cover.width, cover.height, info["duration"])
    video.forget(pid)
    if copy:
        copy.replace(video.copy_path(pid))
    poster = cover.copy()
    poster.thumbnail((video.POSTER_SIZE, video.POSTER_SIZE), Image.Resampling.LANCZOS)
    poster.save(video.poster_path(pid), "JPEG", quality=88)
    save_thumb(con, pid, cover)
    con.execute("delete from frames where photo_id=?", (pid,))
    con.executemany("insert into frames values (?,?,?)",
                    [(pid, t, v.astype(np.float16).tobytes()) for (t, _), v in zip(shots, vecs)])
    con.execute("insert or replace into embeddings values (?,?)", (pid, mean.astype(np.float16).tobytes()))


def index(sample: int | None = None, limit: int | None = None, progress=None, model_lock=None) -> dict:
    """progress(dict) recebe o andamento (usado pelo botão "Atualizar" da interface)."""
    report = {"fase": "procurando", "novas": 0, "removidas": 0, "movidas": 0, "feitas": 0, "total": 0, "erros": 0}
    say = (lambda **k: (report.update(k), progress(dict(report)))) if progress else (lambda **k: report.update(k))
    say()
    con = db.connect()
    files = find_files()
    present = {str(p) for p in files}
    full_run = sample is None and limit is None

    # Fotos que mudaram de pasta: mesmo nome e mesmo tamanho -> só troca o caminho (mantém busca e miniatura).
    rows = con.execute("select id, path, filename, size from photos").fetchall()
    gone = [r for r in rows if r["path"] not in present]
    indexed = {r["path"] for r in rows}
    if full_run and gone:
        by_key = {}
        for r in gone:
            by_key.setdefault((r["filename"], r["size"]), []).append(r)
        for p in files:
            if str(p) in indexed:
                continue
            st = p.stat()
            cand = by_key.get((nfc(p.name), st.st_size))
            if cand:
                r = cand.pop()
                rel = p.relative_to(LIBRARY)
                con.execute("update photos set path=?, folder=?, mtime=? where id=?",
                            (str(p), nfc(rel.parts[0]) if len(rel.parts) > 1 else "", st.st_mtime, r["id"]))
                gone.remove(r)
                report["movidas"] += 1

        # Tira do índice (não do disco!) o que sumiu da biblioteca.
        for r in gone:
            con.execute("delete from photos where id=?", (r["id"],))
            con.execute("delete from tags where photo_id=?", (r["id"],))
            con.execute("delete from tags_edited where photo_id=?", (r["id"],))
            con.execute("delete from embeddings where photo_id=?", (r["id"],))
            con.execute("delete from frames where photo_id=?", (r["id"],))
            (THUMBS / f"{r['id']}.jpg").unlink(missing_ok=True)
            video.forget(r["id"])
        report["removidas"] = len(gone)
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

    print(f"Biblioteca: {len(files)} arquivos · já indexados: {len(files) - len(todo)} · a fazer agora: {len(todo)}"
          f" · movidas: {report['movidas']} · removidas: {report['removidas']}")
    say(fase="indexando", total=len(todo), novas=len(todo))
    if not todo:
        refresh_dups(con)
        say(fase="pronto")
        return report
    model.load()
    t0, done, errors = time.time(), 0, 0

    def embed(images):
        if model_lock:
            with model_lock:
                return model.embed_images(images)
        return model.embed_images(images)

    for i in range(0, len(todo), BATCH):
        batch = todo[i:i + BATCH]
        pics = [p for p in batch if not video.is_video(p)]
        exifs = read_exif(pics) if pics else {}
        thumbs, ids = [], []
        for p in pics:
            e = exifs.get(str(p), {})
            try:
                img = open_image(p, e).convert("RGB")
            except Exception as ex:  # arquivo corrompido ou formato estranho: pula e segue
                errors += 1
                print(f"  ! não consegui abrir {p.name}: {ex}", file=sys.stderr)
                continue
            pid = save_row(con, p, e, img.width, img.height)
            thumbs.append(save_thumb(con, pid, img))
            ids.append(pid)
        if thumbs:
            con.executemany("insert or replace into embeddings values (?,?)",
                            [(pid, v.tobytes()) for pid, v in zip(ids, embed(thumbs).astype(np.float16))])
        con.commit()
        done += len(ids)
        for p in batch:
            if not video.is_video(p):
                continue
            try:
                index_video(con, p, embed)
                con.commit()
                done += 1
            except Exception as ex:
                con.rollback()
                errors += 1
                print(f"  ! não consegui ler o vídeo {p.name}: {ex}", file=sys.stderr)
        # cada lote salvo: pode interromper a qualquer momento
        rate = done / (time.time() - t0)
        left = (len(todo) - i - len(batch)) / rate if rate else 0
        say(feitas=min(i + BATCH, len(todo)), erros=errors)
        print(f"  {min(i + BATCH, len(todo))}/{len(todo)} · {rate:.1f} arquivos/s · faltam ~{left/60:.0f} min", flush=True)
    refresh_dups(con)
    say(fase="pronto", feitas=len(todo), erros=errors)
    print(f"Pronto: {done} indexadas, {errors} com erro, em {(time.time() - t0)/60:.1f} min.")
    return report


def refresh_dups(con) -> None:
    """Cópia idêntica fica escondida atrás da primeira; se a primeira sumiu, a cópia volta a aparecer."""
    con.execute("update photos set dup_of=(select min(p2.id) from photos p2 "
                "where p2.sha1=photos.sha1 and p2.id<photos.id)")
    con.commit()
