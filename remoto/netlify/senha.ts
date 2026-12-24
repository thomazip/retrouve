// Senha de entrada do Retrouve. Tudo (página, dados e fotos) passa por aqui.
// A senha (pode ser um PIN curto) fica na variável SENHA do Netlify, nunca no código. Por ser curta:
//  - errar 5 vezes seguidas bloqueia AQUELE aparelho por 15 min, e cada erro depois disso dobra a espera (até 24 h);
//    (a conta é por aparelho: quem tiver o link não consegue mais trancar a porta para o Thomaz)
//  - o cookie é assinado com CHAVE, aleatória e longa, para ninguém conseguir forjá-lo testando PINs.
// remoto/trocar-senha.sh cria as duas, desconecta todos os aparelhos e zera o bloqueio.
import type { Config, Context } from "@netlify/edge-functions";
import { getStore } from "@netlify/blobs";

const COOKIE = "retrouve";

async function token(senha: string, chave: string): Promise<string> {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(chave), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode("retrouve-entrada:" + senha));
  return [...new Uint8Array(sig)].map(b => b.toString(16).padStart(2, "0")).join("");
}

function igual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

// A conta de erros é por aparelho (quem errar bloqueia só a si mesmo). Um limite geral bem
// mais folgado continua existindo, para ninguém tentar o PIN de mil lugares ao mesmo tempo.
const LIVRES = 5, LIVRES_TODOS = 40, MINUTO = 60_000;
const caixa = () => getStore({ name: "entrada", consistency: "strong" });

/** Conta a tentativa ANTES de conferir a senha, com gravação condicional (várias ao mesmo tempo não furam a conta).
 *  Devolve quantos minutos falta esperar, ou 0 se pode tentar. */
async function contar(chaveBlob: string, livres: number): Promise<number> {
  const store = caixa();
  const atual = await store.getWithMetadata(chaveBlob, { type: "json" });
  const { erros = 0, ate = 0 } = (atual?.data ?? {}) as { erros?: number; ate?: number };
  const agora = Date.now();
  if (agora < ate) return Math.ceil((ate - agora) / MINUTO);
  const n = erros + 1;
  const espera = n < livres ? 0 : Math.min(15 * 2 ** (n - livres), 24 * 60) * MINUTO;
  const r = await store.setJSON(chaveBlob, { erros: n, ate: agora + espera },
    atual?.etag ? { onlyIfMatch: atual.etag } : { onlyIfNew: true });
  return r.modified ? 0 : 1;
}

async function reservar(ip: string, chave: string): Promise<number> {
  const quem = (await token(ip, chave)).slice(0, 24);   // guarda a marca, não o endereço
  const [meu, todos] = await Promise.all([contar("ip-" + quem, LIVRES), contar("todos", LIVRES_TODOS)]);
  return Math.max(meu, todos);
}

async function zerar(ip: string, chave: string) {
  const quem = (await token(ip, chave)).slice(0, 24);
  await Promise.all([caixa().delete("ip-" + quem), caixa().delete("todos")]);
}
const tempo = (min: number) => min < 60 ? `${min} min` : `${Math.ceil(min / 60)} h`;

const pagina = (erro = "") => `<!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"><title>Retrouve</title>
<link rel="apple-touch-icon" href="/img/icone-180.png"><link rel="manifest" href="/manifest.webmanifest">
<meta name="apple-mobile-web-app-capable" content="yes"><meta name="theme-color" content="#E9E3D6">
<meta name="robots" content="noindex">
<style>
@font-face { font-family: Kalnia; font-weight: 500; src: url("/fonts/Kalnia-Medium.ttf"); }
@font-face { font-family: Switzer; font-weight: 500; src: url("/fonts/switzer-500-normal.woff2"); }
html, body { margin: 0; height: 100%; }
body { display: grid; place-items: center; color: #1C2A44; font: 500 16px Switzer, -apple-system, sans-serif;
  background: linear-gradient(rgba(242,236,224,.3), rgba(242,236,224,.55)), url("/img/ceu-constable.jpg") center / cover; }
form { display: grid; gap: 22px; justify-items: center; padding: 24px; }
h1 { margin: 0; font: 500 clamp(34px, 8vw, 54px) Kalnia, serif; letter-spacing: .05em; margin-right: -.05em; }
input { width: min(300px, 80vw); font: 500 18px Switzer, sans-serif; color: #1C2A44; text-align: center; padding: 10px 4px;
  background: transparent; border: 0; border-bottom: 1px solid #45536D; border-radius: 0; outline: 0; -webkit-appearance: none; }
input::placeholder { color: #7A8499; }
button { font: 600 12.5px Switzer, sans-serif; letter-spacing: .14em; text-transform: uppercase; color: #1C2A44; background: none; border: 0; cursor: pointer; padding: 8px; }
p { margin: 0; color: #8a3b2e; font-size: 14px; }
</style></head><body>
<form method="post" action="/entrar">
  <h1>RETROUVE</h1>
  <input name="senha" type="password" placeholder="senha" autocomplete="current-password" autofocus required>
  ${erro ? `<p>${erro}</p>` : ""}
  <button>entrar</button>
</form></body></html>`;

const html = (body: string, status = 200) =>
  new Response(body, { status, headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" } });

export default async (req: Request, context: Context) => {
  const senha = Netlify.env.get("SENHA");
  const chave = Netlify.env.get("CHAVE");
  if (!senha || !chave) return new Response("Senha não configurada: rode remoto/trocar-senha.sh no Mac.", { status: 503 });
  const esperado = await token(senha, chave);
  const url = new URL(req.url);

  if (url.pathname === "/entrar") {
    if (req.method === "POST") {
      const form = await req.formData();
      const ip = context.ip || req.headers.get("x-nf-client-connection-ip") || "desconhecido";
      let falta: number;
      try { falta = await reservar(ip, chave); }
      catch (e) { console.error(e); return html(pagina("Não consegui conferir agora. Tente daqui a pouco."), 503); }
      if (falta) return html(pagina(`Muitas tentativas. Espere ${tempo(falta)}.`), 429);
      // compara as duas assinaturas (sempre do mesmo tamanho): nem o tamanho da senha vaza
      if (igual(await token(String(form.get("senha") ?? ""), chave), esperado)) {
        await zerar(ip, chave);
        context.cookies.set({ name: COOKIE, value: esperado, path: "/", httpOnly: true, secure: true, sameSite: "Lax", maxAge: 60 * 60 * 24 * 365 });
        return new Response(null, { status: 303, headers: { location: "/" } });
      }
      return html(pagina("Senha errada. Tente de novo."), 401);
    }
    return html(pagina());
  }

  if (igual(context.cookies.get(COOKIE) ?? "", esperado)) return; // segue para o arquivo

  const pedePagina = req.method === "GET" && (url.pathname === "/" || url.pathname.endsWith(".html"));
  return pedePagina ? html(pagina(), 401) : new Response("Entre com a senha.", { status: 401 });
};

export const config: Config = {
  path: "/*",
  // o que a tela de senha e o ícone do iPhone precisam ver antes de entrar (nada de fotos)
  excludedPath: ["/fonts/*", "/img/*", "/manifest.webmanifest"],
};
