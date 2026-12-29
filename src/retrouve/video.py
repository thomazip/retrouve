"""Vídeos, via ffmpeg: dados, momentos para a busca, capa e cópia em MP4. O original só é lido."""
import io, re, subprocess
from pathlib import Path

from imageio_ffmpeg import get_ffmpeg_exe   # ffmpeg próprio, dentro do .venv: não depende do que há no Mac
from PIL import Image

from .config import VIDEO_EXTENSIONS, VIDEOS

# O que o app do Mac e o Safari tocam direto; o resto ganha uma cópia em MP4 na pasta do índice.
PLAYABLE_EXT = {".mp4", ".mov", ".m4v"}
PLAYABLE_CODECS = {"h264", "hevc"}
TYPES = {".mp4": "video/mp4", ".m4v": "video/mp4", ".mov": "video/quicktime"}
POSTER_SIZE = 1800


def is_video(p) -> bool:
    return Path(p).suffix.lower() in VIDEO_EXTENSIONS


def _run(args: list[str], limit: int) -> bytes:
    # limit (segundos): um ffmpeg preso não pode parar a atualização do índice
    r = subprocess.run([get_ffmpeg_exe(), "-v", "error", *args], capture_output=True, stdin=subprocess.DEVNULL, timeout=limit)
    if r.returncode:
        raise ValueError((r.stderr.decode(errors="replace").strip().splitlines() or ["falha do ffmpeg"])[-1])
    return r.stdout


def probe(p: Path) -> dict:
    """Codec e duração, lidos do resumo que o ffmpeg mostra do arquivo."""
    r = subprocess.run([get_ffmpeg_exe(), "-hide_banner", "-i", str(p)], capture_output=True,
                       stdin=subprocess.DEVNULL, timeout=60)
    text = r.stderr.decode(errors="replace")
    codec = re.search(r"Stream #0.*?: Video: (\w+)", text)
    dur = re.search(r"Duration: (\d+):(\d+):(\d+(?:\.\d+)?)", text)
    if not codec:
        raise ValueError("sem imagem de vídeo ou arquivo corrompido")
    seconds = int(dur[1]) * 3600 + int(dur[2]) * 60 + float(dur[3]) if dur else 0
    if seconds <= 0:
        raise ValueError("vídeo sem duração")
    return {"codec": codec[1], "duration": seconds}


def moments(duration: float) -> list[float]:
    """Um momento a cada ~4 s, entre 3 e 16, sempre longe do começo e do fim (costumam ser pretos)."""
    n = max(3, min(16, round(duration / 4)))
    return [round(duration * (k + 0.5) / n, 3) for k in range(n)]


def frame(p: Path, t: float) -> Image.Image | None:
    data = _run(["-ss", str(t), "-i", str(p), "-map", "0:v:0", "-frames:v", "1",
                 "-f", "image2pipe", "-c:v", "mjpeg", "-q:v", "2", "-pix_fmt", "yuvj420p", "-strict", "unofficial", "-"], 120)
    return Image.open(io.BytesIO(data)).convert("RGB") if data else None


def needs_copy(p: Path, codec: str) -> bool:
    return p.suffix.lower() not in PLAYABLE_EXT or codec not in PLAYABLE_CODECS


def make_copy(p: Path, dest: Path) -> None:
    """Cópia em MP4 (H.264, até 1920 px) só para assistir."""
    tmp = dest.with_suffix(".parcial.mp4")
    try:
        _run(["-y", "-i", str(p), "-map", "0:v:0", "-map", "0:a:0?",
              "-vf", "scale='trunc(iw*min(1,1920/max(iw,ih))/2)*2':'trunc(ih*min(1,1920/max(iw,ih))/2)*2'",
              "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p",
              "-c:a", "aac", "-b:a", "160k", "-movflags", "+faststart", str(tmp)], 3 * 3600)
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
