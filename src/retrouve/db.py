import sqlite3
from .config import DATA, DB_PATH, THUMBS, VIDEOS

SCHEMA = """
create table if not exists photos (
  id integer primary key,
  path text unique not null,
  folder text, filename text,
  size integer, mtime real, sha1 text,
  width integer, height integer,
  taken_at text, camera text, lens text,
  iso integer, fnumber real, exposure real, focal real,
  lat real, lon real,
  faces integer,
  dup_of integer,
  duration real,   -- segundos; vazio = foto
  indexed_at text
);
create table if not exists tags (
  photo_id integer not null, label text not null, conf real,
  primary key (photo_id, label)
);
-- fotos cujas tags foram corrigidas à mão: o indexador nunca sobrescreve essas tags
create table if not exists tags_edited (
  photo_id integer primary key, edited_at text
);
create table if not exists embeddings (
  photo_id integer primary key, vec blob not null
);
-- momentos de cada vídeo: a busca acha o vídeo por qualquer um deles
create table if not exists frames (
  photo_id integer not null, t real not null, vec blob not null,
  primary key (photo_id, t)
);
create index if not exists idx_photos_sha1 on photos(sha1);
create index if not exists idx_photos_taken on photos(taken_at);
create index if not exists idx_tags_label on tags(label);
"""

def connect() -> sqlite3.Connection:
    DATA.mkdir(parents=True, exist_ok=True)
    THUMBS.mkdir(parents=True, exist_ok=True)
    VIDEOS.mkdir(parents=True, exist_ok=True)
    con = sqlite3.connect(DB_PATH, check_same_thread=False)
    con.row_factory = sqlite3.Row
    con.execute("pragma journal_mode=wal")
    con.executescript(SCHEMA)
    if "duration" not in {r[1] for r in con.execute("pragma table_info(photos)")}:   # índice de antes dos vídeos
        con.execute("alter table photos add column duration real")
        con.commit()
    return con
