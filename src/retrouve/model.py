"""SigLIP 2: embeddings de imagem e de texto, no mesmo espaço."""
import os

# O modelo já está no cache: não consulta a internet ao carregar (mais rápido e privado).
os.environ.setdefault("HF_HUB_OFFLINE", "1")
os.environ.setdefault("TRANSFORMERS_VERBOSITY", "error")
import numpy as np
import torch
from transformers import AutoModel, AutoProcessor
from .config import MODEL

_model = _proc = None
DEVICE = "mps" if torch.backends.mps.is_available() else "cpu"

def load():
    global _model, _proc
    if _model is None:
        _model = AutoModel.from_pretrained(MODEL).eval().to(DEVICE)
        _proc = AutoProcessor.from_pretrained(MODEL)
    return _model, _proc

def _norm(t) -> np.ndarray:
    t = getattr(t, "pooler_output", t)
    t = torch.nn.functional.normalize(t.float(), dim=-1)
    return t.cpu().numpy().astype(np.float32)

@torch.no_grad()
def embed_images(images) -> np.ndarray:
    model, proc = load()
    x = proc(images=images, return_tensors="pt").to(DEVICE)
    return _norm(model.get_image_features(**x))

@torch.no_grad()
def embed_text(texts) -> np.ndarray:
    model, proc = load()
    x = proc(text=[t.lower() for t in texts], padding="max_length", max_length=64,
             truncation=True, return_tensors="pt").to(DEVICE)
    return _norm(model.get_text_features(**x))
