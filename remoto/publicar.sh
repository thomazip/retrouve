#!/bin/zsh
# Atualiza o site do Retrouve na nuvem (Netlify), para abrir de qualquer lugar com o Mac desligado.
# 1) exporta do índice do Mac (só converte fotos novas ou alteradas)
# 2) envia para o Netlify (só os arquivos que mudaram)
# Primeira vez: rode "npx netlify-cli login" e autorize no navegador.
set -e
PROJ=${0:A:h:h}
SITE_ID=db71529a-19cd-43d9-9575-6afbdd4c3254   # projeto retrouve-fotos-7k2q no Netlify
cd $PROJ
HF_HUB_OFFLINE=1 .venv/bin/retrouve exportar
cd ~/Library/Application\ Support/Retrouve/site
npm install --silent --no-audit --no-fund   # biblioteca do bloqueio por tentativas
npx -y netlify-cli@latest deploy --prod --dir publico --site $SITE_ID --message "Retrouve $(date '+%Y-%m-%d %H:%M')"
echo "Pronto: https://retrouve-fotos-7k2q.netlify.app"
