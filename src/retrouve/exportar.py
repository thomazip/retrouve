"""Exporta o Retrouve como site estático (para abrir de qualquer lugar, com o Mac desligado).

Gera em ~/Library/Application Support/Retrouve/site/:
  publico/index.html      a mesma interface, em modo estático
  publico/dados.json      fotos (sem caminho e sem GPS), tags em português, pastas, anos, sessões
  publico/emb.bin         vetores SigLIP 2 das fotos (float16), para "Parecidas" e a busca por cena no navegador
  publico/thumb/<id>.jpg  miniaturas de 640 px
  publico/full/<id>.jpg   versão para ver de 1800 px (sem EXIF)
  netlify/edge-functions/senha.ts e netlify.toml   a senha de entrada

Vídeos não vão para o site (pesados demais para a nuvem gratuita): ficam só no Mac.
Os originais nunca são tocados. Só fotos novas ou alteradas são convertidas de novo.
"""
import json, shutil, sqlite3
from pathlib import Path

import numpy as np

from .config import DATA, DB_PATH, THUMBS
from .tags_pt import pt

SITE = DATA / "site"
PUB = SITE / "publico"
UI = Path(__file__).parent / "ui"
REMOTO = Path(__file__).resolve().parents[2] / "remoto" / "netlify"
FULL_MAX = 1800

FIELDS = "id, folder, filename, width, height, taken_at, camera, lens, iso, fnumber, exposure, focal, faces, mtime, path"


def exportar(progress=print):
    con = sqlite3.connect(DB_PATH)
    con.row_factory = sqlite3.Row
    for d in (PUB / "thumb", PUB / "full", PUB / "fonts", PUB / "img"):
        d.mkdir(parents=True, exist_ok=True)

    photos = [dict(r) for r in con.execute(f"select {FIELDS} from photos "
                                             "where dup_of is null and duration is null order by taken_at desc")]
    tags = {}
    for r in con.execute("select photo_id, label from tags order by photo_id, conf desc"):
        tags.setdefault(r[0], []).append(pt(r[1]))
    ids = [p["id"] for p in photos]

    # vetores, na mesma ordem de "ids"
    vec = {r[0]: np.frombuffer(r[1], np.float16) for r in con.execute("select photo_id, vec from embeddings")}
    keep = [i for i in ids if i in vec]
    np.stack([vec[i] for i in keep]).astype("<f2").tofile(PUB / "emb.bin")

    # miniaturas e versões para ver (só as que faltam ou mudaram)
    stamp_file = SITE / "versoes.json"
    stamps = json.loads(stamp_file.read_text()) if stamp_file.exists() else {}
    from .server import full_image
    todo = [p for p in photos if stamps.get(str(p["id"])) != p["mtime"] or not (PUB / "full" / f"{p['id']}.jpg").exists()]
    for k, p in enumerate(todo, 1):
        pid = p["id"]
        src = THUMBS / f"{pid}.jpg"
        if src.exists():
            shutil.copyfile(src, PUB / "thumb" / f"{pid}.jpg")
        try:
            res = full_image(pid, FULL_MAX)
            if res:
                (PUB / "full" / f"{pid}.jpg").write_bytes(res[0])
                stamps[str(pid)] = p["mtime"]
        except Exception as ex:
            progress(f"  não consegui converter {p['filename']}: {ex}")
        if k % 25 == 0 or k == len(todo):
            progress(f"  fotos convertidas: {k} de {len(todo)}")
            stamp_file.write_text(json.dumps(stamps))
    # tira do site o que saiu do índice
    alive = {str(i) for i in ids}
    for d in ("thumb", "full"):
        for f in (PUB / d).glob("*.jpg"):
            if f.stem not in alive:
                f.unlink()
    stamps = {k: v for k, v in stamps.items() if k in alive}
    stamp_file.write_text(json.dumps(stamps))

    # dados
    sessions = {}
    for p in photos:
        if p["taken_at"]:
            sessions.setdefault((p["folder"], p["taken_at"][:10]), []).append(p["id"])
    out_photos = []
    for p in photos:
        p = {k: v for k, v in p.items() if k not in ("path", "mtime")}
        p["ext"] = "jpg"
        out_photos.append(p)
    folders = {}
    years = {}
    folder_years = {}
    for p in photos:
        folders[p["folder"]] = folders.get(p["folder"], 0) + 1
        y = (p["taken_at"] or "")[:4] or None
        years[y] = years.get(y, 0) + 1
        if y:
            folder_years.setdefault(p["folder"], set()).add(y)
    dados = {
        "photos": out_photos,
        "tags": {str(k): v for k, v in tags.items() if k in alive or str(k) in alive},
        "emb_ids": keep,
        "meta": {"total": len(photos), "duplicates": 0,
                 "folders": [{"folder": f, "n": n, "years": sorted(folder_years.get(f, ()), reverse=True)} for f, n in sorted(folders.items(), key=lambda x: x[0] or "")],
                 "years": [{"y": y, "n": n} for y, n in sorted(years.items(), key=lambda x: x[0] or "", reverse=True)]},
        "sessions": [{"folder": f, "day": d, "n": len(v), "ids": sorted(v, key=lambda i: next(
                      (p["taken_at"] for p in photos if p["id"] == i), ""))}
                     for (f, d), v in sorted(sessions.items(), key=lambda x: x[0][1], reverse=True) if len(v) >= 4],
    }
    (PUB / "dados.json").write_text(json.dumps(dados, ensure_ascii=False, separators=(",", ":")))

    # interface, fontes e imagens
    html = (UI / "index.html").read_text()
    html = html.replace("<head>", "<head>\n<script>window.RETROUVE_ESTATICO = true;</script>", 1)
    (PUB / "index.html").write_text(html)
    for d in ("fonts", "img"):
        for f in (UI / d).iterdir():
            if f.is_file():
                shutil.copyfile(f, PUB / d / f.name)
    manifest = {"name": "Retrouve", "short_name": "Retrouve", "lang": "pt-BR", "start_url": "/", "scope": "/",
                "display": "standalone", "background_color": "#E9E3D6", "theme_color": "#E9E3D6",
                "icons": [{"src": "/img/icone-192.png", "sizes": "192x192", "type": "image/png"},
                          {"src": "/img/icone-512.png", "sizes": "512x512", "type": "image/png"}]}
    (PUB / "manifest.webmanifest").write_text(json.dumps(manifest))

    # senha (Netlify)
    (SITE / "netlify" / "edge-functions").mkdir(parents=True, exist_ok=True)
    shutil.copyfile(REMOTO / "senha.ts", SITE / "netlify" / "edge-functions" / "senha.ts")
    for nome in ("netlify.toml", "package.json"):
        shutil.copyfile(REMOTO / nome, SITE / nome)

    size = sum(f.stat().st_size for f in PUB.rglob("*") if f.is_file())
    progress(f"Site pronto em {SITE} ({len(photos)} fotos, {size / 1e6:.0f} MB).")
    return SITE
