"""Busca no índice. Usado pela interface (server.py) e pelo MCP (mcp_server.py)."""
import threading
from pathlib import Path

import numpy as np

from . import db, model

con = db.connect()
lock = threading.RLock()  # SQLite e o modelo (MPS) são usados por uma thread de cada vez
_cache = {"n": -1, "f_ids": np.zeros(0, int), "F": np.zeros((0, 768), np.float32), "ids": np.zeros(0, int), "V": np.zeros((0, 768), np.float32)}

FIELDS = ("id, folder, filename, width, height, taken_at, camera, lens, iso, fnumber, "
          "exposure, focal, lat, lon, faces, duration, path")


def vectors():
    with lock:
        n = con.execute("select count(*) from embeddings").fetchone()[0]
        if n != _cache["n"]:
            rows = con.execute("select photo_id, vec from embeddings").fetchall()
            _cache["ids"] = np.array([r[0] for r in rows], int)
            _cache["V"] = (np.stack([np.frombuffer(r[1], np.float16) for r in rows]).astype(np.float32)
                           if rows else np.zeros((0, 768), np.float32))
            # momentos dos vídeos
            rows = con.execute("select photo_id, vec from frames").fetchall()
            _cache["f_ids"] = np.array([r[0] for r in rows], int)
            _cache["F"] = (np.stack([np.frombuffer(r[1], np.float16) for r in rows]).astype(np.float32)
                           if rows else np.zeros((0, 768), np.float32))
            _cache["n"] = n
        return _cache["ids"], _cache["V"]


def invalidate():
    """Depois de reindexar: recarrega os vetores na próxima busca."""
    with lock:
        _cache["n"] = -1


def row(r, keep_path=False) -> dict:
    d = dict(r)
    if not keep_path:
        d.pop("path", None)
    return d


def filtered_ids(folder=None, year=None) -> set[int]:
    sql, args = "select id from photos where dup_of is null", []
    if folder:
        sql += " and folder=?"; args.append(folder)
    if year:
        sql += " and substr(taken_at,1,4)=?"; args.append(str(year))
    return {r[0] for r in con.execute(sql, args)}


def resolve_folder(name: str | None) -> str | None:
    """Aceita 'basquete' ou '01 - Basquete'."""
    if not name:
        return None
    folders = [r[0] for r in con.execute("select distinct folder from photos")]
    for f in folders:
        if f.lower() == name.lower() or name.lower() in f.lower():
            return f
    return name


def search(q, folder=None, year=None, offset=0, limit=120, keep_path=False):
    with lock:
        allowed = filtered_ids(folder, year)
        if not q:
            ph = ",".join("?" * len(allowed)) or "null"
            rows = con.execute(f"select {FIELDS} from photos where id in ({ph}) "
                               f"order by taken_at desc limit ? offset ?", [*allowed, limit, offset]).fetchall()
            return {"total": len(allowed), "items": [row(r, keep_path) for r in rows]}
        ids, V = vectors()
        mask = np.array([i in allowed for i in ids], bool)
        ids, V = ids[mask], V[mask]
        if not len(ids):
            return {"total": 0, "items": []}
        t = model.embed_text([q])[0]
        s = V @ t
        # vídeo: vale o momento que mais combina com a busca
        pos = {int(i): k for k, i in enumerate(ids)}
        for i, v in zip(_cache["f_ids"], _cache["F"] @ t):
            k = pos.get(int(i))
            if k is not None and v > s[k]:
                s[k] = v
        order = np.argsort(-s)
        keep = order[s[order] >= max(s[order[0]] * 0.62, 0.02)][:300]
        page = keep[offset:offset + limit]
        by_id = {r["id"]: r for r in con.execute(
            f"select {FIELDS} from photos where id in ({','.join('?' * len(page)) or 'null'})",
            [int(ids[k]) for k in page])}
        items = [dict(row(by_id[int(ids[k])], keep_path), score=round(float(s[k]), 3))
                 for k in page if int(ids[k]) in by_id]
        return {"total": len(keep), "items": items}


def similar(pid: int, limit=60, keep_path=False):
    with lock:
        ids, V = vectors()
        hit = np.where(ids == pid)[0]
        if not len(hit):
            return {"total": 0, "items": []}
        s = V @ V[hit[0]]
        allowed = filtered_ids()
        order = [k for k in np.argsort(-s) if ids[k] != pid and int(ids[k]) in allowed][:limit]
        rows = {r["id"]: r for r in con.execute(f"select {FIELDS} from photos")}
        items = [dict(row(rows[int(ids[k])], keep_path), score=round(float(s[k]), 3)) for k in order]
        return {"total": len(items), "items": items}


def meta():
    with lock:
        folders = con.execute("select folder, count(*) n from photos where dup_of is null "
                              "group by folder order by folder").fetchall()
        years = con.execute("select substr(taken_at,1,4) y, count(*) n from photos where dup_of is null "
                            "group by y order by y desc").fetchall()
        by_folder = {}   # anos de cada álbum: a interface só oferece os que têm fotos
        for f, y in con.execute("select distinct folder, substr(taken_at,1,4) y from photos where dup_of is null "
                                "and taken_at is not null order by y desc"):
            by_folder.setdefault(f, []).append(y)
        total = con.execute("select count(*) from photos where dup_of is null").fetchone()[0]
        dups = con.execute("select count(*) from photos where dup_of is not null").fetchone()[0]
        return {"total": total, "duplicates": dups,
                "folders": [dict(r, years=by_folder.get(r["folder"], [])) for r in folders], "years": [dict(r) for r in years]}


def set_tags(pid: int, tags: list[str]) -> list[str]:
    """Troca as tags de uma foto pelas que o Thomaz escreveu (só no índice). Marca a foto para o indexador não sobrescrever."""
    clean, seen = [], set()
    for t in tags:
        t = " ".join(str(t).split()).strip().lower()[:60]
        if t and t not in seen:
            seen.add(t); clean.append(t)
    with lock:
        if not con.execute("select 1 from photos where id=?", (pid,)).fetchone():
            raise KeyError(pid)
        con.execute("delete from tags where photo_id=?", (pid,))
        con.executemany("insert into tags values (?,?,?)",
                        [(pid, t, 1.0 - i * 0.001) for i, t in enumerate(clean)])
        con.execute("insert into tags_edited values (?, datetime('now')) "
                    "on conflict(photo_id) do update set edited_at=excluded.edited_at", (pid,))
        con.commit()
    return clean


def detail(pid: int, keep_path=False):
    with lock:
        r = con.execute(f"select {FIELDS}, size, dup_of from photos where id=?", (pid,)).fetchone()
        if not r:
            return None
        d = row(r, keep_path)
        d["ext"] = Path(r["path"]).suffix.lower().lstrip(".")
        d["tags"] = [t[0] for t in con.execute(
            "select label from tags where photo_id=? order by conf desc", (pid,))]
        d["copies"] = [x[0] for x in con.execute(
            "select folder||'/'||filename from photos where sha1=(select sha1 from photos where id=?) "
            "and id<>?", (pid, pid))]
        return d


def path_of(pid: int) -> str | None:
    with lock:
        r = con.execute("select path from photos where id=?", (pid,)).fetchone()
        return r[0] if r else None


def sessions(min_photos: int = 4) -> list[dict]:
    """Sessões = mesma pasta + mesmo dia (um jogo, um culto)."""
    with lock:
        rows = con.execute(
            "select folder, substr(taken_at,1,10) day, count(*) n from photos "
            "where dup_of is null and taken_at is not null group by folder, day "
            "having n >= ? order by day desc", (min_photos,)).fetchall()
        return [dict(r) for r in rows]


def rediscover(skip: str | None = None, limit: int = 60) -> dict:
    """Sorteia uma sessão (diferente da última vista) e devolve as fotos dela."""
    import random
    from datetime import date
    all_s = sessions()
    if not all_s:
        return {"session": None, "items": [], "total": 0}
    pool = [s for s in all_s if f"{s['folder']}|{s['day']}" != skip] or all_s
    s = random.choice(pool)
    with lock:
        rows = con.execute(
            f"select {FIELDS} from photos where dup_of is null and folder=? and substr(taken_at,1,10)=? "
            "order by taken_at limit ?", (s["folder"], s["day"], limit)).fetchall()
    s["days_ago"] = (date.today() - date.fromisoformat(s["day"])).days
    s["index"] = all_s.index(s) + 1
    s["sessions"] = len(all_s)
    s["key"] = f"{s['folder']}|{s['day']}"
    return {"session": s, "items": [row(r) for r in rows], "total": s["n"]}
