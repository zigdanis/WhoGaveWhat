import { AuthorizationError, CimdFetchError, type AuthRequest } from "@cloudflare/workers-oauth-provider";
import type { AuthenticationResponseJSON } from "@simplewebauthn/server";
import { z } from "zod";
import { addAgent, MAX_AGENT_NAME, removeAgent, type AgentProps } from "./agents";
import { PASSKEY_INPUT, RECORDS_KEY_INFO } from "./cipher";
import type { Env } from "./env";
import { HttpError, readBody, sha256 } from "./http";
import { authenticate, loginOptions } from "./passkeys";

const TEXTS = {
  en: {
    title: "Who Gave What: agent access",
    heading: "Let an agent into your gift journal?",
    access: "{client} will be able to read, add, change and delete your people and gifts. Access goes to {host}.",
    published: "The app is published by {domain}.",
    unverified: "The app chose this name itself; nobody has checked it.",
    allow: "Allow with a passkey",
    stranger: "If you did not start this, close the page.",
    noPasskey: "No passkey yet? First turn on agent access in the Who Gave What app.",
    cancelled: "You did not sign in. If you have no passkey yet, first turn on agent access in the app.",
    agents_off: "Agent access is off. Turn it on in the Who Gave What app, then reload this page.",
    too_many_agents: "Too many agents are connected. Disconnect one in the Who Gave What app, then reload this page.",
    wrong_key: "This browser can't decrypt your data. Open the page on your iPhone, or make an agent key in the app.",
    unknown_passkey: "This passkey no longer opens a journal. Turn on agent access in the app, then reload this page.",
    failed: "That did not work. Reload the page and try again.",
  },
  ru: {
    title: "Who Gave What: доступ агента",
    heading: "Открыть агенту журнал подарков?",
    access: "{client} сможет читать, добавлять, менять и удалять ваших людей и подарки. Доступ получит {host}.",
    published: "Программу выпустил {domain}.",
    unverified: "Программа назвала себя сама, это имя никто не проверял.",
    allow: "Разрешить с ключом входа",
    stranger: "Если вы этого не начинали, закройте страницу.",
    noPasskey: "Ещё нет ключа входа? Сначала включите доступ агентов в приложении «Кто Чё».",
    cancelled: "Вход не выполнен. Если ключа входа ещё нет, сначала включите доступ агентов в приложении.",
    agents_off: "Доступ агентов выключен. Включите его в приложении «Кто Чё» и обновите страницу.",
    too_many_agents: "Подключено слишком много агентов. Отключите лишнего в приложении «Кто Чё» и обновите страницу.",
    wrong_key: "Этот браузер не может расшифровать ваши данные. Откройте страницу на iPhone или создайте ключ агента в приложении.",
    unknown_passkey: "Этот ключ входа больше не открывает журнал. Включите доступ агентов в приложении и обновите страницу.",
    failed: "Не получилось. Обновите страницу и попробуйте ещё раз.",
  },
};

export async function showAuthorizePage(request: Request, env: Env): Promise<Response> {
  const oauth = await parse(request, env);
  const client = await env.OAUTH_PROVIDER.describeConsent(oauth);
  const options = await loginOptions(env, "authorize");
  const language = preferredLanguage(request);
  const texts = TEXTS[language];
  const { cancelled, agents_off, too_many_agents, wrong_key, unknown_passkey, failed } = texts;
  const nonce = crypto.randomUUID();
  const html = `<!doctype html>
<html lang="${language}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${texts.title}</title>
<style nonce="${nonce}">
:root { color-scheme: light dark; }
body { margin: 0 auto; max-width: 26rem; padding: 3rem 1.25rem; font: 1.0625rem/1.5 system-ui, sans-serif; }
h1 { font-size: 1.5rem; line-height: 1.25; }
b { overflow-wrap: anywhere; }
button { width: 100%; margin-top: 1rem; padding: .875rem; border: 0; border-radius: .875rem;
  background: #4b45c6; color: #fff; font: inherit; font-weight: 600; cursor: pointer; }
button:disabled { opacity: .6; }
.note { color: GrayText; }
</style>
</head>
<body>
<h1>${texts.heading}</h1>
<p>${fill(texts.access, { client: displayName(client.clientName) || client.clientId, host: client.redirectHost })}</p>
<p>${client.clientDomain ? fill(texts.published, { domain: client.clientDomain }) : texts.unverified}</p>
<p><b>${texts.stranger}</b></p>
<button id="allow">${texts.allow}</button>
<p id="status" role="status"></p>
<p class="note">${texts.noPasskey}</p>
<script nonce="${nonce}">
const options = ${script(options)};
const texts = ${script({ cancelled, agents_off, too_many_agents, wrong_key, unknown_passkey, failed })};
const encoder = new TextEncoder();
const button = document.getElementById("allow");
const status = document.getElementById("status");
button.onclick = async () => {
  button.disabled = true;
  status.textContent = "";
  let credential;
  try {
    const publicKey = PublicKeyCredential.parseRequestOptionsFromJSON(options);
    publicKey.extensions = { prf: { eval: { first: encoder.encode(${script(PASSKEY_INPUT)}) } } };
    credential = await navigator.credentials.get({ publicKey });
  } catch {
    status.textContent = texts.cancelled;
    button.disabled = false;
    return;
  }
  try {
    const secret = credential.getClientExtensionResults().prf?.results?.first;
    if (!secret) {
      status.textContent = texts.wrong_key;
      return;
    }
    const key = await crypto.subtle.deriveBits(
      { name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: encoder.encode(${script(RECORDS_KEY_INFO)}) },
      await crypto.subtle.importKey("raw", secret, "HKDF", false, ["deriveBits"]),
      256,
    );
    const response = await fetch(location.href, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        // The passkey's secret is among the extension results, and only the key made from it is needed.
        credential: { ...credential.toJSON(), clientExtensionResults: {} },
        key: btoa(String.fromCharCode(...new Uint8Array(key))),
      }),
    });
    const result = await response.json();
    if (response.ok) location.assign(result.redirectTo);
    else status.textContent = texts[result.error] ?? texts.failed;
  } catch {
    status.textContent = texts.failed;
  }
};
</script>
</body>
</html>`;
  return new Response(html, {
    headers: {
      "content-type": "text/html; charset=utf-8",
      "content-security-policy": `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
    },
  });
}

/** The page posts to its own address, so the OAuth request is checked again and never has to be stored. */
export async function approve(request: Request, env: Env): Promise<Response> {
  const oauth = await parse(new Request(request.url), env);
  const { credential, key } = await readBody(request, approvalSchema, 32_768);
  const accountId = await authenticate(
    env,
    credential as unknown as AuthenticationResponseJSON,
    "authorize",
    await sha256(Uint8Array.fromBase64(key)),
  );
  const client = await env.OAUTH_PROVIDER.describeConsent(oauth);
  const agentId = await addAgent(env, accountId, { name: displayName(client.clientName) || client.redirectHost });
  try {
    const { redirectTo } = await env.OAUTH_PROVIDER.completeAuthorization({
      request: oauth,
      userId: accountId,
      metadata: { agentId },
      scope: ["journal"],
      // The library encrypts these with the agent's token, which it does not store.
      props: { accountId, agentId, key } satisfies AgentProps,
      // One client can be connected from several machines.
      revokeExistingGrants: false,
    });
    return Response.json({ redirectTo });
  } catch (error) {
    await removeAgent(env, accountId, agentId);
    throw error;
  }
}

async function parse(request: Request, env: Env): Promise<AuthRequest> {
  let oauth: AuthRequest;
  try {
    oauth = await env.OAUTH_PROVIDER.parseAuthRequest(request);
  } catch (error) {
    if (error instanceof AuthorizationError || error instanceof CimdFetchError) throw new HttpError(400, "invalid_request");
    throw error;
  }
  if (!oauth.codeChallenge) throw new HttpError(400, "pkce_required");
  return oauth;
}

export const credentialSchema = z.looseObject({ id: z.string().min(1).max(1024), response: z.looseObject({}) });
// A 32-byte key.
const approvalSchema = z.object({ credential: credentialSchema, key: z.base64().length(44) });

/** Whichever of the page's languages the browser puts first. */
function preferredLanguage(request: Request): "en" | "ru" {
  const languages = request.headers.get("accept-language") ?? "";
  return languages.match(/\b(en|ru)\b/i)?.[1].toLowerCase() === "ru" ? "ru" : "en";
}

/** Anyone can register a client under any name, so invisible and direction-changing characters go, and so does length. */
function displayName(name: string): string {
  const visible = name.replace(/[\p{C}\s]+/gu, " ").trim();
  return visible.length > MAX_AGENT_NAME ? `${visible.slice(0, MAX_AGENT_NAME).toWellFormed()}…` : visible;
}

function fill(template: string, values: Record<string, string>): string {
  return template.replace(/\{(\w+)\}/g, (_, key: string) => `<b>${escapeHTML(values[key])}</b>`);
}

function escapeHTML(value: string): string {
  return value.replace(/[&<>"']/g, (character) => `&#${character.charCodeAt(0)};`);
}

function script(value: unknown): string {
  return JSON.stringify(value).replaceAll("<", "\\u003c");
}
