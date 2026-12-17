# Retrouve

> *Retrouve* (francês): "reencontra". Achar de novo a foto que eu pensei ter perdido.

App pessoal para **ver e buscar** as minhas fotos de fotografia em segundos, com busca por texto livre ("goleiro defendendo", "pessoas rezando na igreja"). Tudo roda no Mac: nenhuma foto sai da máquina.

## O que ele faz (fase 1)

- **Lê** `~/Pictures/Photos` (sem `00 - Temporário`). As fotos originais nunca são movidas, alteradas ou apagadas.
- Para cada foto, guarda num índice local:
  - data, câmera, lente, ISO, abertura, velocidade, focal e GPS (via **exiftool**);
  - uma miniatura de 640 px;
  - tags de cena e número de rostos (via **Apple Vision**);
  - um embedding **SigLIP 2** (`google/siglip2-base-patch16-256`), que permite buscar por texto em português;
  - um hash do arquivo, para marcar cópias idênticas.
- RAW (`.ARW`, `.CR3`) é lido pela prévia JPEG embutida no próprio arquivo.
- A interface mostra a grade de fotos, filtra por pasta e ano, abre a foto com os detalhes e acha **fotos parecidas**.

## Como usar

```bash
cd ~/Projetos/retrouve
uv run retrouve index              # indexa o que for novo ou mudou (retoma de onde parou)
uv run retrouve index --amostra 50 # teste com 50 fotos sorteadas
uv run retrouve serve              # abre a interface em http://localhost:8790
uv run retrouve mcp                # servidor MCP (o Claude chama sozinho)
```

### MCP (buscar conversando com o Claude)

Instalado no Claude Code com:

```bash
claude mcp add retrouve --scope user -- uv --directory ~/Projetos/retrouve run retrouve mcp
```

Ferramentas: `buscar_fotos`, `fotos_parecidas`, `detalhes_da_foto`, `resumo_da_biblioteca`, `mostrar_no_finder`, `abrir_no_retrouve`. Elas devolvem **só texto** (data, pasta, câmera, caminho e link `http://localhost:8790/?foto=ID`): nenhuma imagem é enviada ao Claude.

A indexação salva a cada lote de 16 fotos: dá para interromper (Ctrl+C) e rodar de novo depois.

## Onde ficam os dados

`~/Library/Application Support/Retrouve/`
- `retrouve.db`: o índice (SQLite)
- `thumbs/`: as miniaturas

Apagar essa pasta só apaga o índice; as fotos continuam intactas. O modelo SigLIP 2 fica no cache do Hugging Face (`~/.cache/huggingface`).

## Código

| Arquivo | O que faz |
|---|---|
| `src/retrouve/config.py` | caminhos, pastas excluídas, modelo, porta |
| `src/retrouve/indexer.py` | varre a biblioteca, lê EXIF, gera miniatura, tags e embedding |
| `src/retrouve/vision.py` | Apple Vision (tags e rostos) |
| `src/retrouve/model.py` | SigLIP 2 (imagem e texto) |
| `src/retrouve/busca.py` | busca no índice (usada pela interface e pelo MCP) |
| `src/retrouve/server.py` | servidor local (só `127.0.0.1`) |
| `src/retrouve/mcp_server.py` | servidor MCP |
| `src/retrouve/ui/index.html` | a interface (tema claro, papel washi, grão; fontes Shippori Mincho, Zen Kaku Gothic New e Courier Prime em `ui/fonts`) |

## Próximas fases

- Rostos com nome (agrupar e nomear pessoas)
- Vídeos (frames adaptativos, colagem e análise)
- Local inferido (fotos sem GPS herdam o local de fotos do celular no mesmo dia)
- Coleção **"Pessoal"** separada, com o Fotos da Apple (desligada por padrão, sem prints)
- Arquivo e backup 3-2-1 com HD externo
