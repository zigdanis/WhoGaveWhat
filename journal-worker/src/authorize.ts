import { AuthorizationError, CimdFetchError, type AuthRequest } from "@cloudflare/workers-oauth-provider";
import type { AuthenticationResponseJSON } from "@simplewebauthn/server";
import { z } from "zod";
import { agentsEpoch } from "./accounts";
import type { Env } from "./env";
import { HttpError, readBody } from "./http";
import { authenticate, loginOptions } from "./passkeys";

/** What every request of a connected agent carries. */
export interface AgentProps {
  accountId: string;
  epoch: number;
}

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
    unknown_passkey: "This passkey no longer opens a journal. Turn on agent access in the app, then reload this page.",
    failed: "That did not work. Reload the page and try again.",
  },
  ru: {
    title: "Who Gave What: доступ агента",
    heading: "Открыть агенту журнал подарков?",
    access: "{client} сможет читать, добавлять, менять и удалять ваших людей и подарки. Доступ получит {host}.",
    published: "Программу выпустил {domain}.",
    unverified: "Программа назвала себя сама, это имя никто не проверял.",
    allow: "Разрешить с ключом доступа",
    stranger: "Если вы этого не начинали, закройте страницу.",
    noPasskey: "Ещё нет ключа доступа? Сначала включите доступ агентов в приложении «Кто Чё».",
    cancelled: "Вход не выполнен. Если ключа доступа ещё нет, сначала включите доступ агентов в приложении.",
    agents_off: "Доступ агентов выключен. Включите его в приложении «Кто Чё» и обновите страницу.",
    unknown_passkey: "Этот ключ доступа больше не открывает журнал. Включите доступ агентов в приложении и обновите страницу.",
    failed: "Не получилось. Обновите страницу и попробуйте ещё раз.",
  },
};

const MAX_CLIENT_NAME = 80;

export async function showAuthorizePage(request: Request, env: Env): Promise<Response> {
  const oauth = await parse(request, env);
  const client = await env.OAUTH_PROVIDER.describeConsent(oauth);
  const options = await loginOptions(env, "authorize");
  const language = preferredLanguage(request);
  const texts = TEXTS[language];
  const { cancelled, agents_off, unknown_passkey, failed } = texts;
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
const texts = ${script({ cancelled, agents_off, unknown_passkey, failed })};
const button = document.getElementById("allow");
const status = document.getElementById("status");
button.onclick = async () => {
  button.disabled = true;
  status.textContent = "";
  let credential;
  try {
    credential = await navigator.credentials.get({
      publicKey: PublicKeyCredential.parseRequestOptionsFromJSON(options),
    });
  } catch {
    status.textContent = texts.cancelled;
    button.disabled = false;
    return;
  }
  try {
    const response = await fetch(location.href, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(credential.toJSON()),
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
  const response = await readBody(request, credentialSchema, 32_768);
  const accountId = await authenticate(env, response as unknown as AuthenticationResponseJSON, "authorize");
  const epoch = await agentsEpoch(env, accountId);
  if (epoch === null) throw new HttpError(403, "agents_off");
  const { redirectTo } = await env.OAUTH_PROVIDER.completeAuthorization({
    request: oauth,
    userId: accountId,
    metadata: {},
    scope: ["journal"],
    props: { accountId, epoch } satisfies AgentProps,
    // One client can be connected from several machines.
    revokeExistingGrants: false,
  });
  return Response.json({ redirectTo });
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

/** Whichever of the page's languages the browser puts first. */
function preferredLanguage(request: Request): "en" | "ru" {
  const languages = request.headers.get("accept-language") ?? "";
  return languages.match(/\b(en|ru)\b/i)?.[1].toLowerCase() === "ru" ? "ru" : "en";
}

/** Anyone can register a client under any name, so invisible and direction-changing characters go, and so does length. */
function displayName(name: string): string {
  const visible = name.replace(/[\p{C}\s]+/gu, " ").trim();
  return visible.length > MAX_CLIENT_NAME ? `${visible.slice(0, MAX_CLIENT_NAME).toWellFormed()}…` : visible;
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
