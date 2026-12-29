# Retrouve

> *Retrouve* (francês): "reencontra". Achar de novo a foto que eu pensei ter perdido.

App pessoal para **ver e buscar** as minhas fotos de fotografia em segundos, com busca por texto livre ("goleiro defendendo", "pessoas rezando na igreja"). Tudo roda no Mac: nenhuma foto sai da máquina.

## O que ele faz (fase 1)

- **Lê** `~/Pictures/Photos`. As fotos originais nunca são movidas, alteradas ou apagadas.
- Para cada foto, guarda num índice local:
  - data, câmera, lente, ISO, abertura, velocidade, focal e GPS (via **exiftool**);
  - uma miniatura de 640 px;
  - tags de cena e número de rostos (via **Apple Vision**);
  - um embedding **SigLIP 2** (`google/siglip2-base-patch16-256`), que permite buscar por texto em português;
  - um hash do arquivo, para marcar cópias idênticas.
- RAW (`.ARW`, `.CR3`) é lido pela prévia JPEG embutida no próprio arquivo.
- **Vídeos** (`.mp4`, `.mov`, `.m4v`, `.avi`, `.mkv`, `.mts`, `.m2ts`, `.3gp`), via **ffmpeg** (vem junto, pelo pacote `imageio-ffmpeg`): lê de 3 a 16 momentos de cada um, então a busca acha o vídeo por qualquer cena dele. A capa é o momento mais representativo. Formatos que o Mac não toca direto (AVI, MKV…) ganham uma cópia em MP4 na pasta do índice; o original não muda.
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

### Site na nuvem (abre com o Mac desligado)

`remoto/publicar.sh` exporta o índice como site estático (`retrouve exportar`, em `~/Library/Application Support/Retrouve/site`) e publica no Netlify (projeto `retrouve-fotos-7k2q`). Rode de novo sempre que adicionar fotos; só o que mudou é convertido e enviado.

- Vão para a nuvem: miniaturas (640 px) e versões para ver (1800 px, **sem EXIF e sem GPS**), tags em português, pastas, datas e os vetores das fotos. Os originais ficam só no Mac.
- **Senha** na entrada (função `remoto/netlify/senha.ts`); a senha fica na variável `SENHA` do projeto no Netlify. Trocar lá + publicar de novo desconecta todos os aparelhos.
- Busca: por palavras (tags, pasta, câmera) instantânea; **busca pela cena** baixa o mesmo SigLIP 2 em versão int8 (~285 MB) no navegador, uma vez, e guarda. Nos testes, das 10 primeiras fotos, 8 a 10 são as mesmas do Mac.
- **Vídeos não vão para o site**, só fotos (pesam demais para a nuvem gratuita).
- No site não há Atualizar, lápis das tags nem Finder: corrija no Mac e publique de novo.

### Usar de longe pela rede do Mac (alternativa)

A versão web (`http://localhost:8790`) é a mesma do app do Mac (RETROUVE em Kalnia, azul-noite, grade justificada, tags editáveis) e funciona no iPhone: arrastar para os lados troca de foto, para baixo fecha, tocar esconde a placa, **Baixar** entrega o original.

1. **Motor sempre ligado no Mac:** `remoto/sempre-ligado.sh` (desfazer: `remoto/sempre-ligado.sh desligar`). Liga sozinho ao iniciar o Mac e, na tomada, impede o Mac de dormir sozinho (`caffeinate -s`). Log em `~/Library/Logs/Retrouve/motor.log`. O app do Mac usa esse mesmo motor.
2. **Tailscale** (grátis, rede privada só entre os seus aparelhos; nada fica aberto na internet): instalar no Mac, no iPhone (App Store) e no PC, entrar com a mesma conta.
3. No Mac: `tailscale serve --bg 8790`. O endereço fica `https://<nome-do-mac>.<sua-rede>.ts.net` (aparece em `tailscale serve status`).
4. No iPhone, abrir o endereço no Safari > Compartilhar > **Adicionar à Tela de Início**: vira um app com o ícone do R.

O motor continua ouvindo só em `127.0.0.1`; quem entrega para os outros aparelhos é o Tailscale. O Mac precisa estar ligado (tampa aberta ou com monitor) e na tomada.

A indexação salva a cada lote de 16 fotos: dá para interromper (Ctrl+C) e rodar de novo depois.

## Onde ficam os dados

`~/Library/Application Support/Retrouve/`
- `retrouve.db`: o índice (SQLite)
- `thumbs/`: as miniaturas
- `videos/`: capa grande de cada vídeo e cópias em MP4

Apagar essa pasta só apaga o índice; as fotos continuam intactas. O modelo SigLIP 2 fica no cache do Hugging Face (`~/.cache/huggingface`).

## Código

| Arquivo | O que faz |
|---|---|
| `src/retrouve/config.py` | caminhos, pastas excluídas, modelo, porta |
| `src/retrouve/indexer.py` | varre a biblioteca, lê EXIF, gera miniatura, tags e embedding |
| `src/retrouve/video.py` | vídeos: dados, momentos, capa e cópia em MP4 (ffmpeg) |
| `src/retrouve/vision.py` | Apple Vision (tags e rostos) |
| `src/retrouve/model.py` | SigLIP 2 (imagem e texto) |
| `src/retrouve/busca.py` | busca no índice (usada pela interface e pelo MCP) |
| `src/retrouve/server.py` | servidor local (só `127.0.0.1`) |
| `src/retrouve/mcp_server.py` | servidor MCP |
| `src/retrouve/ui/index.html` | a versão web (mesmo visual do app; Kalnia e Switzer em `ui/fonts`; ícones do iPhone em `ui/img`) |
| `src/retrouve/ui/img/fundos.json` | pinturas do fundo (domínio público), as mesmas na web e no app do Mac |
| `ferramentas/fundos.py` | baixa e prepara as pinturas (corte, tamanho, contraste das letras). Para pôr ou tirar uma, editar a lista `FUNDOS`, rodar e recompilar o app |
| `remoto/sempre-ligado.sh` | deixa o motor sempre ligado (LaunchAgent) para usar de longe |

## Próximas fases

- Rostos com nome (agrupar e nomear pessoas)
- Local inferido (fotos sem GPS herdam o local de fotos do celular no mesmo dia)
- Coleção **"Pessoal"** separada, com o Fotos da Apple (desligada por padrão, sem prints)
- Arquivo e backup 3-2-1 com HD externo

## Licença

Código sob a licença [MIT](LICENSE). As fontes e as pinturas incluídas têm licenças próprias e não fazem parte dela.
