"""Vídeos, via ffmpeg: dados, momentos para a busca, capa e cópia em MP4. O original só é lido."""
import io, json, subprocess
from pathlib import Path

from PIL import Image

from .config import VIDEO_EXTENSIONS, VIDEOS

# O que o app do Mac e o Safari tocam direto; o resto ganha uma cópia em MP4 na pasta do índice.
PLAYABLE_EXT = {".mp4", ".mov", ".m4v"}
PLAYABLE_CODECS = {"h264", "hevc"}
TYPES = {".mp4": "video/mp4", ".m4v": "video/mp4", ".mov": "video/quicktime"}
POSTER_SIZE = 1800


def is_video(p) -> bool:
    return Path(p).suffix.lower() in VIDEO_EXTENSIONS


def _run(cmd: list[str]) -> bytes:
    r = subprocess.run(cmd, capture_output=True, stdin=subprocess.DEVNULL)
    if r.returncode:
        raise ValueError((r.stderr.decode(errors="replace").strip().splitlines() or ["falha do ffmpeg"])[-1])
    return r.stdout


def probe(p: Path) -> dict:
    d = json.loads(_run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                         "stream=codec_name,duration:format=duration", "-of", "json", str(p)]))
    if not d.get("streams"):
        raise ValueError("sem imagem de vídeo")
    s = d["streams"][0]
    dur = float(d.get("format", {}).get("duration") or s.get("duration") or 0)
    if dur <= 0:
        raise ValueError("vídeo sem duração")
    return {"codec": s.get("codec_name"), "duration": dur}


def moments(duration: float) -> list[float]:
    """Um momento a cada ~4 s, entre 3 e 16, sempre longe do começo e do fim (costumam ser pretos)."""
    n = max(3, min(16, round(duration / 4)))
    return [round(duration * (k + 0.5) / n, 3) for k in range(n)]


def frame(p: Path, t: float) -> Image.Image | None:
    data = _run(["ffmpeg", "-v", "error", "-ss", str(t), "-i", str(p), "-map", "0:v:0", "-frames:v", "1",
                 "-f", "image2pipe", "-c:v", "mjpeg", "-q:v", "2", "-pix_fmt", "yuvj420p", "-strict", "unofficial", "-"])
    return Image.open(io.BytesIO(data)).convert("RGB") if data else None


def needs_copy(p: Path, codec: str) -> bool:
    return p.suffix.lower() not in PLAYABLE_EXT or codec not in PLAYABLE_CODECS


def make_copy(p: Path, dest: Path) -> None:
    """Cópia em MP4 (H.264, até 1920 px) só para assistir."""
    tmp = dest.with_suffix(".parcial.mp4")
    try:
        _run(["ffmpeg", "-v", "error", "-y", "-i", str(p), "-map", "0:v:0", "-map", "0:a:0?",
              "-vf", "scale='trunc(iw*min(1,1920/max(iw,ih))/2)*2':'trunc(ih*min(1,1920/max(iw,ih))/2)*2'",
              "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p",
              "-c:a", "aac", "-b:a", "160k", "-movflags", "+faststart", str(tmp)])
        tmp.replace(dest)
    finally:
        tmp.unlink(missing_ok=True)


def poster_path(pid: int) -> Path:
    return VIDEOS / f"{pid}.jpg"


def copy_path(pid: int) -> Path:
    return VIDEOS / f"{pid}.mp4"


def forget(pid: int) -> None:
    """Apaga só o que o Retrouve gerou para o vídeo."""
    poster_path(pid).unlink(missing_ok=True)
    copy_path(pid).unlink(missing_ok=True)
