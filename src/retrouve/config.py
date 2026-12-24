"""Caminhos e ajustes do Retrouve."""
import os, unicodedata
from pathlib import Path

# Biblioteca: só a pasta Photos (fotos finais de fotografia). Ver nota "Retrouve" no vault.
LIBRARY = Path.home() / "Pictures" / "Photos"
# Pastas de manuseio que não contam como fotos finais.
EXCLUDE_DIRS = {unicodedata.normalize("NFC", "00 - Temporário")}
EXTENSIONS = {".jpg", ".jpeg", ".png", ".tif", ".tiff", ".heic", ".arw", ".cr2", ".cr3", ".dng"}
RAW_EXTENSIONS = {".arw", ".cr2", ".cr3", ".dng"}

DATA = Path.home() / "Library" / "Application Support" / "Retrouve"
DB_PATH = DATA / "retrouve.db"
THUMBS = DATA / "thumbs"

MODEL = "google/siglip2-base-patch16-256"
THUMB_SIZE = 640
TAG_MIN_CONFIDENCE = 0.35
PORT = int(os.environ.get("RETROUVE_PORT", 8790))  # outra porta só para testes
