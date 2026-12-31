import { OAuthProvider } from "@cloudflare/workers-oauth-provider";
import type { AuthenticationResponseJSON, RegistrationResponseJSON } from "@simplewebauthn/server";
import { z } from "zod";
import { deleteAccount } from "./accounts";
import {
  addAgent,
  agentKeySchema,
  GRANT_DAYS,
  listAgents,
  openAgentKey,
  recordUse,
  removeAgent,
  setAgentsEnabled,
  type AgentProps,
} from "./agents";
import { approve, credentialSchema, showAuthorizePage } from "./authorize";
import type { Env } from "./env";
import { HttpError, readBody } from "./http";
import { sync, syncRequestSchema } from "./journal";
import { logUnexpected } from "./log";
import { handleMcp } from "./mcp";
import { login, loginOptions, register, registrationOptions } from "./passkeys";
import { endSession, requireSession } from "./tokens";

const DAY = 86_400;
const MAX_SYNC_BYTES = 1_500_000;
const MAX_AUTH_BYTES = 32_768;

const optionsSchema = z.object({ ceremony: z.enum(["register", "login"]) });
const keyHash = z.hex().length(64);
const verifySchema = z.discriminatedUnion("ceremony", [
  z.object({ ceremony: z.literal("register"), response: credentialSchema, keyHash: keyHash.nullable().default(null) }),
  z.object({ ceremony: z.literal("login"), response: credentialSchema, keyHash }),
]);
const agentsSchema = z.object({ enabled: z.boolean() });

async function route(request: Request, env: Env): Promise<Response> {
  switch (`${request.method} ${new URL(request.url).pathname}`) {
    case "GET /health":
      return new Response("ok");
    case "GET /.well-known/apple-app-site-association":
      return Response.json({ webcredentials: { apps: [env.APPLE_APP_ID] } });

    case "GET /authorize":
      return showAuthorizePage(request, env);
    case "POST /authorize":
      return approve(request, env);

    case "POST /auth/options": {
      const { ceremony } = await readBody(request, optionsSchema, MAX_AUTH_BYTES);
      return Response.json(ceremony === "register" ? await registrationOptions(env) : await loginOptions(env, "login"));
    }
    case "POST /auth/verify": {
      const answer = await readBody(request, verifySchema, MAX_AUTH_BYTES);
      const token =
        answer.ceremony === "register"
          ? await register(env, answer.response as unknown as RegistrationResponseJSON, answer.keyHash)
          : await login(env, answer.response as unknown as AuthenticationResponseJSON, answer.keyHash);
      return Response.json({ token });
    }

    case "POST /api/sync": {
      const { accountId } = await requireSession(request, env);
      return Response.json(await sync(env.DB, accountId, await readBody(request, syncRequestSchema, MAX_SYNC_BYTES)));
    }
    case "GET /api/agents":
      return Response.json(await listAgents(env, (await requireSession(request, env)).accountId));
    case "POST /api/agents": {
      const { accountId } = await requireSession(request, env);
      const id = await addAgent(env, accountId, await readBody(request, agentKeySchema, 4096));
      return Response.json({ id });
    }
    case "DELETE /api/agents": {
      const { accountId } = await requireSession(request, env);
      const id = new URL(request.url).searchParams.get("id");
      if (!id) throw new HttpError(400, "invalid_request");
      await removeAgent(env, accountId, id);
      return new Response(null, { status: 204 });
    }
    case "PUT /api/agents": {
      const { accountId } = await requireSession(request, env);
      const { enabled } = await readBody(request, agentsSchema, 1024);
      await setAgentsEnabled(env, accountId, enabled);
      return new Response(null, { status: 204 });
    }
    case "DELETE /api/session":
      await endSession(env, await requireSession(request, env));
      return new Response(null, { status: 204 });
    case "DELETE /api/account":
      await deleteAccount(env, await requireSession(request, env, true));
      return new Response(null, { status: 204 });

    default:
      throw new HttpError(404, "not_found");
  }
}

function errorResponse(error: unknown): Response {
  if (error instanceof HttpError) return Response.json({ error: error.code }, { status: error.status });
  logUnexpected(error);
  return Response.json({ error: "server_error" }, { status: 500 });
}

function withSecurityHeaders(response: Response): Response {
  const secured = new Response(response.body, response);
  if (!secured.headers.has("cache-control")) secured.headers.set("cache-control", "no-store");
  secured.headers.set("referrer-policy", "no-referrer");
  secured.headers.set("strict-transport-security", "max-age=31536000");
  secured.headers.set("x-content-type-options", "nosniff");
  secured.headers.set("x-robots-tag", "noindex");
  return secured;
}

const createProvider = (origin: string) =>
  new OAuthProvider<Env>({
    apiRoute: "/mcp",
    apiHandler: {
      fetch: (request, env, ctx) => {
        const agent = ctx.props as AgentProps;
        ctx.waitUntil(recordUse(env, agent));
        return handleMcp(request, env, agent);
      },
    },
    defaultHandler: { fetch: (request, env) => route(request, env).catch(errorResponse) },
    // Besides the tokens given out here, an agent can use a key made in the app.
    resolveExternalToken: async ({ token, env }) => {
      const props = await openAgentKey(env, token);
      return props && { props, audience: `${origin}/mcp` };
    },
    authorizeEndpoint: "/authorize",
    tokenEndpoint: "/oauth/token",
    clientRegistrationEndpoint: "/oauth/register",
    clientIdMetadataDocumentEnabled: true,
    // A connection lasts as long as the agent uses it at least once in this time.
    refreshTokenTTL: GRANT_DAYS * DAY,
    refreshTokenIdleTTL: GRANT_DAYS * DAY,
    // A registration is renewed only in the second half of its life, so it has to live twice as long.
    clientRegistrationTTL: 2 * GRANT_DAYS * DAY,
    scopesSupported: ["journal"],
    requiredScopes: ["journal"],
    resourceMetadata: { resource: `${origin}/mcp`, resource_name: "Who Gave What" },
  });

let provider: OAuthProvider<Env> | undefined;

export default {
  async fetch(request, env, ctx) {
    const { pathname } = new URL(request.url);
    const limit = /^\/(authorize$|auth\/|oauth\/)/.test(pathname)
      ? env.AUTH_LIMIT
      : /^\/(api\/|mcp(\/|$))/.test(pathname)
        ? env.API_LIMIT
        : null;
    const admitted = await limit?.limit({ key: request.headers.get("cf-connecting-ip") ?? "unknown" });
    if (admitted?.success === false) return withSecurityHeaders(errorResponse(new HttpError(429, "rate_limited")));
    provider ??= createProvider(env.ORIGIN);
    return withSecurityHeaders(await provider.fetch(request, env, ctx));
  },
} satisfies ExportedHandler<Env>;
