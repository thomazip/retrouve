# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Users
Thomaz, fotógrafo esportivo (basquete, futebol society) e de igreja no Rio de Janeiro, que fotografa como segunda renda. Usa o Retrouve no MacBook, em casa, para reencontrar fotos que já fez: para novos trabalhos e edições, ou quando amigos, família e atletas pedem uma foto antiga.

## Product Purpose
Ver e buscar a biblioteca de fotos finais (`~/Pictures/Photos`, ~900 fotos de 2010 a 2026) em segundos, descrevendo a cena em português ("goleiro defendendo", "pastor pregando"). Sucesso: achar a foto certa sem lembrar nome de arquivo, pasta ou data, e redescobrir fotos esquecidas.

## Positioning
Busca semântica 100% local sobre as fotos de trabalho do próprio fotógrafo, com o índice no Mac e nenhuma foto enviada para fora. O Google Fotos e o Fotos da Apple misturam selfies e capturas de tela; o Retrouve só olha o portfólio.

## Operating Context
- Fluxo do Thomaz: cartão → edição no Mac → JPEG final em `~/Pictures/Photos/<pasta>` → backup semanal para o Google Drive.
- Abre pelo `Retrouve.app` (servidor local em `http://localhost:8790`, fecha sozinho após 45 min sem uso).
- Também é usado conversando com o Claude pelo MCP, que devolve links `?foto=ID` e `?q=busca`.

## Capabilities and Constraints
- Busca por texto livre (SigLIP 2), filtro por pasta e ano, fotos parecidas, detalhes (data, câmera, lente, ajustes, tags do Apple Vision, rostos), mostrar no Finder, baixar cópia JPEG.
- Pastas: Basquete, Futebol, Igreja, Retratos, Street & Dia a Dia, Destaques & Favoritos, archive.
- Nunca altera, move ou apaga originais. Tudo roda local; nenhuma imagem sai do Mac.
- Primeiro só no Mac; depois da conclusão, portar para o iPhone (a interface deve ser responsiva desde já).
- Abertura confirmada (2026-12-17): **redescobrir** (uma seleção que muda a cada abertura) além da busca.
- Foto aberta confirmada (2026-12-17): **foto grande, mas não em tela cheia**, com dados e ações aparecendo embaixo ao passar o mouse; nada de painel lateral.

## Brand Commitments
- Nome: **Retrouve** (francês, "reencontra").
- Pedidos visuais do Thomaz (2026-12-17): tema claro; pegada japonesa/vintage com grão evidente; sem bordas e painel lateral de "programa de edição"; responsivo e com animações.
- Referências não são regras: variar estilo e fontes. Não repetir as fontes do Prise (Libre Bodoni, Public Sans) nem da versão anterior do Retrouve (Shippori Mincho, Zen Kaku Gothic New, Courier Prime).

## Evidence on Hand
As fotos reais da biblioteca (miniaturas em `~/Library/Application Support/Retrouve/thumbs`). Nenhum depoimento, número ou claim de marketing: é um app pessoal.

## Product Principles
1. A foto é a protagonista; a interface recua.
2. Achar em segundos: a busca está sempre a um toque.
3. Redescobrir é tão importante quanto buscar.
4. Nada sai do Mac, nada é alterado.
