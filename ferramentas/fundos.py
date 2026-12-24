"""Baixa e prepara as pinturas de fundo (domínio público): corta bordas, limita a 2560 px e clareia as escuras,
para as letras azul-noite continuarem legíveis. Gera src/retrouve/ui/img/fundo-*.jpg e fundos.json
(usados pela versão web, pelo site e pelo app do Mac). Uso: .venv/bin/python ferramentas/fundos.py"""
import io, json, time, urllib.request, urllib.parse
from pathlib import Path
import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
IMG = Path(__file__).resolve().parents[1] / "src/retrouve/ui/img"
CACHE = Path.home() / "Library/Caches/Retrouve/fundos"
WM = "https://commons.wikimedia.org/wiki/Special:FilePath/"
CMA = "https://openaccess-cdn.clevelandart.org/"
# id, tema, origem, autor, título, ano, corte (esq, topo, dir, base em fração), foco (% horizontal, para a tela em pé do iPhone)
# Dois por tema. A lista final sai intercalada: um de cada tema, depois o segundo de cada.
B = (.015, .02, .015, .02)
FUNDOS = [
    ("ceu", "Nuvens", None, "John Constable", "Estudo de nuvens", "c. 1822", None, 50),
    ("denis-poente", "Nuvens", "Simon Alexandre Clément Denis (Flemish - Study of Clouds with a Sunset near Rome - Google Art Project.jpg", "Simon Denis", "Nuvens ao pôr do sol perto de Roma", "c. 1790", B, 50),
    ("monet-pourville", "Mar", "CMA:125234", "Claude Monet", "Maré baixa em Pourville", "1882", B, 70),
    ("caillebotte", "Mar", "CMA:91231", "Gustave Caillebotte", "Casas em Trouville", "1884", B, 35),
    ("lane-boston", "Barcos", "CMA:163456", "Fitz Henry Lane", "Porto de Boston", "c. 1846–47", B, 78),
    ("boudin-bordeaux", "Barcos", "CMA:153388", "Eugène Boudin", "Vista de Bordeaux", "1874", B, 60),
    ("bonington-veneza", "Cidades", "CMA:152765", "Richard Parkes Bonington", "O Palácio Ducal, Veneza", "1826", B, 60),
    ("goyen-emmerich", "Cidades", "CMA:135840", "Jan van Goyen", "Vista de Emmerich", "1645", B, 45),
    ("wilson-gales", "Montanhas", "CMA:154962", "Richard Wilson", "Cader Idris, País de Gales", "c. 1774", B, 55),
    ("cezanne", "Montanhas", "CMA:135185", "Paul Cézanne", "Monte Sainte-Victoire", "c. 1904", B, 45),
    ("monet-ninfeias", "Jardins", "CMA:136510", "Claude Monet", "Ninfeias (Agapanthus)", "c. 1915–26", B, 40),
    ("monet-antibes", "Jardins", "CMA:95272", "Claude Monet", "Casa do jardineiro em Antibes", "1888", B, 45),
    ("inness-outono", "Bosques", "CMA:134072", "George Inness", "Dia ensolarado de outono", "1892", B, 35),
    ("pissarro-bosque", "Bosques", "CMA:128392", "Camille Pissarro", "Beira do bosque perto de L’Hermitage", "1879", B, 50),
    ("sena", "Rios", "CMA:119703", "Autor desconhecido", "Margens do Sena", "sem data", B, 45),
    ("ruysdael-castelo", "Rios", "CMA:147464", "Salomon van Ruysdael", "Castelo à beira do rio", "1644", B, 70),
]
PAPEL = np.array([242, 236, 224]) / 255


def baixar(nome):
    CACHE.mkdir(parents=True, exist_ok=True)
    f = CACHE / (urllib.parse.quote(nome, safe="")[:120] + ".img")
    if f.exists():
        return f
    ua = {"User-Agent": "art-background-picker/1.0 (personal use)"}
    if nome.startswith("CMA:"):
        d = json.load(urllib.request.urlopen(urllib.request.Request(f"https://openaccess-api.clevelandart.org/api/artworks/{nome[4:]}", headers=ua), timeout=30))["data"]
        assert d["share_license_status"] == "CC0"
        print("   ", nome, d["title"], "|", [c["description"] for c in d["creators"]], "|", d["creation_date"])
        url = d["images"]["print"]["url"]
    else:
        url = WM + urllib.parse.quote(nome)
    for t in range(4):
        try:
            f.write_bytes(urllib.request.urlopen(urllib.request.Request(url, headers=ua), timeout=60).read())
            return f
        except urllib.error.HTTPError as e:
            if e.code != 429 or t == 3:
                raise
            time.sleep(5 * (t + 1))


def lum(rgb):
    c = np.where(rgb <= .04045, rgb / 12.92, ((rgb + .055) / 1.055) ** 2.4)
    return c @ [.2126, .7152, .0722]


def contraste(im, tinta):
    """Pior contraste da letra entre faixas do quadro, com o papel por cima como na tela (mais forte embaixo)."""
    a = np.asarray(im.resize((160, 100)), float) / 255
    y = np.linspace(0, 1, 100)
    lavado = np.interp(y, [0, .3, .75, 1], [.24, .40, .56, .56])[:, None, None]
    L = lum(a * (1 - lavado) + PAPEL * lavado)
    t = lum(np.array([int(tinta[i:i + 2], 16) for i in (0, 2, 4)]) / 255)
    return min((np.percentile(f, 12) + .05) / (t + .05) for f in np.array_split(L, 6))


def suavizar(im, k):
    """Clareia como impresso antigo: abre os meios-tons e desbota de leve para o papel, mantendo o desenho das sombras."""
    a = (np.asarray(im, np.float32) / 255) ** (1 - .5 * k)
    a = a + (PAPEL.astype(np.float32) - a) * (.45 * k)
    return Image.fromarray((a.clip(0, 1) * 255 + .5).astype(np.uint8))


def main():
    por_tema = {}
    for id, tema, origem, autor, titulo, ano, corte, foco in FUNDOS:
        arq = "ceu-constable.jpg" if id == "ceu" else f"fundo-{id}.jpg"
        if origem:
            im = Image.open(baixar(origem)).convert("RGB")
            w, h = im.size
            im = im.crop((int(w * corte[0]), int(h * corte[1]), int(w * (1 - corte[2])), int(h * (1 - corte[3]))))
            im.thumbnail((2560, 2000), Image.LANCZOS)
            antes = contraste(im, "45536D")
            mini, k = im.resize((320, 200)), 0.0
            while contraste(suavizar(mini, k), "45536D") < 3.4 and k < .95:   # só o necessário (o céu do Constable dá ~3,4)
                k += .05
            im = suavizar(im, k) if k else im
            im.save(IMG / arq, "JPEG", quality=82, optimize=True, progressive=True)
        else:
            im = Image.open(IMG / arq).convert("RGB"); antes = contraste(im, "45536D"); k = 0
        print(f"{id:17} {im.size} k {k:.2f} | datas {antes:.2f} -> {contraste(im, '45536D'):.2f} | títulos {contraste(im, '1C2A44'):.2f} | {(IMG / arq).stat().st_size // 1024} KB", flush=True)
        por_tema.setdefault(tema, []).append({"id": id, "tema": tema, "arquivo": arq, "autor": autor, "titulo": titulo, "ano": ano, "foco": foco})
    lista = [t[i] for i in range(max(map(len, por_tema.values()))) for t in por_tema.values() if i < len(t)]
    usados = {x["arquivo"] for x in lista}
    for f in IMG.glob("fundo-*.jpg"):   # sai o que não está mais na lista
        if f.name not in usados:
            f.unlink()
    (IMG / "fundos.json").write_text(json.dumps(lista, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    main()
