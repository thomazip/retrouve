#!/bin/zsh
# Escolhe ou troca a senha do site do Retrouve. A senha vai só para o Netlify (variável SENHA), nunca para um arquivo.
# Trocar a senha desconecta todos os aparelhos e zera o bloqueio por tentativas erradas.
set -e
PROJ=${0:A:h:h}
export NETLIFY_SITE_ID=db71529a-19cd-43d9-9575-6afbdd4c3254   # projeto retrouve-fotos-7k2q
SITE=~/Library/Application\ Support/Retrouve/site
echo "Nova senha do Retrouve (não aparece enquanto você digita)."
read -rs "S1?Senha: "; echo
read -rs "S2?Repita: "; echo
[[ "$S1" == "$S2" ]] || { echo "As duas não são iguais. Nada mudou; rode de novo."; exit 1; }
(( ${#S1} >= 4 )) || { echo "Use pelo menos 4 caracteres. Nada mudou; rode de novo."; exit 1; }
[[ "$S1" != -* && "$S1" != " "* && "$S1" != *" " ]] || { echo "Não comece com hífen nem use espaço no começo ou no fim. Nada mudou; rode de novo."; exit 1; }
cd $SITE
echo "Salvando no Netlify..."
npx -y netlify-cli@latest env:set SENHA "$S1" --force >/dev/null 2>&1 || { echo "O Netlify não aceitou. A senha antiga continua valendo."; exit 1; }
unset S1 S2
npx -y netlify-cli@latest env:set CHAVE "$(openssl rand -hex 32)" --force >/dev/null 2>&1 || { echo "Não consegui salvar a chave no Netlify. Rode de novo."; exit 1; }
cp $PROJ/remoto/netlify/senha.ts netlify/edge-functions/senha.ts
cp $PROJ/remoto/netlify/{netlify.toml,package.json} .
npm install --silent --no-audit --no-fund
echo "Atualizando o site para a senha nova valer..."
npx -y netlify-cli@latest deploy --prod --dir publico --site $NETLIFY_SITE_ID --message "Senha trocada" >/dev/null 2>&1 \
  || { echo "A senha foi salva, mas o site não atualizou. Rode remoto/publicar.sh."; exit 1; }
# zera o bloqueio geral (os bloqueios por aparelho caem sozinhos: a CHAVE nova muda a marca de cada um)
for k in todos tentativas; do npx -y netlify-cli@latest blobs:delete entrada $k --force >/dev/null 2>&1 || true; done
echo "Pronto. Entre com a senha nova em https://retrouve-fotos-7k2q.netlify.app"
