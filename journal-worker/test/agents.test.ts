import { env } from "cloudflare:test";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { Env } from "../src/env";
import {
  approval,
  authorizePath,
  call,
  connectAgent,
  exchange,
  gift,
  makeAgentKey,
  pageChallenge,
  person,
  readRpc,
  REDIRECT,
  RESOURCE,
  rpc,
  send,
  signUp,
  sync,
  TestPasskey,
  tool,
  type Account,
} from "./helpers";

let account: Account;
beforeEach(async () => {
  account = await signUp();
  await sync(account, 0, [person("ann", { name: "Аня" }), person("bob"), gift("g1")], { selfPersonId: "ann" });
});
const setAgents = (enabled: boolean, overrides?: Partial<Env>) =>
  send("PUT", "/api/agents", { enabled }, account.token, overrides);
const TOOLS = [
  "list_people",
  "add_people",
  "update_people",
  "delete_people",
  "list_gifts",
  "add_gifts",
  "update_gifts",
  "delete_gifts",
];

describe("connecting", () => {
  it("leaves no agent behind when the grant cannot be saved", async () => {
    const { path } = await authorizePath();
    const body = await approval(account.passkey, pageChallenge(await (await call(path)).text()));
    const kv = env.OAUTH_KV;
    const put = () => Promise.reject(new Error("KV is down"));
    const broken = { list: kv.list.bind(kv), get: kv.get.bind(kv), delete: kv.delete.bind(kv), put } as unknown as KVNamespace;
    expect((await send("POST", path, body, undefined, { OAUTH_KV: broken })).status).toBe(500);
    expect(await listAgents()).toEqual([]);
  });

  it("advertises how to sign in", async () => {
    const unauthorized = await send("POST", "/mcp", {});
    expect(unauthorized.status).toBe(401);
    const metadataURL = `${env.ORIGIN}/.well-known/oauth-protected-resource/mcp`;
    expect(unauthorized.headers.get("www-authenticate")).toContain(`resource_metadata="${metadataURL}"`);
    expect(await (await call(metadataURL)).json()).toMatchObject({
      resource: RESOURCE,
      authorization_servers: [env.ORIGIN],
      scopes_supported: ["journal"],
    });
    expect(await (await call("/.well-known/oauth-authorization-server")).json()).toMatchObject({
      issuer: env.ORIGIN,
      registration_endpoint: `${env.ORIGIN}/oauth/register`,
      code_challenge_methods_supported: ["S256"],
      client_id_metadata_document_supported: true,
    });
  });

  it("gives an agent a journal it can refresh its access to", async () => {
    const { client_id, refresh_token, access_token } = await connectAgent(account);
    expect((await tool(access_token, "list_gifts", {})).total).toBe(1);
    const refreshed = await exchange({ grant_type: "refresh_token", refresh_token, client_id });
    const { access_token: next } = await refreshed.json<{ access_token: string }>();
    expect(next).not.toBe(access_token);
    expect((await tool(next, "list_gifts", {})).total).toBe(1);
  });

  it("keeps a client registered for as long as its connection can last", async () => {
    await authorizePath();
    const [client] = (await env.OAUTH_KV.list({ prefix: "client:" })).keys;
    // Renewed only in the second half of this time, so a connection used once in 90 days never outlives it.
    expect(client.expiration! - Date.now() / 1000).toBeGreaterThan(179 * 86_400);
  });

  it("needs the journal owner's passkey and a challenge made for this page", async () => {
    const { path } = await authorizePath();
    const page = async () => pageChallenge(await (await call(path)).text());
    const stranger = await TestPasskey.create();
    expect((await send("POST", path, await approval(stranger, await page()))).status).toBe(403);
    const { challenge } = await (await send("POST", "/auth/options", { ceremony: "login" })).json<any>();
    expect((await send("POST", path, await approval(account.passkey, challenge))).status).toBe(403);
    const response = await account.passkey.sign(await page());
    const keyHash = await account.passkey.keyHash();
    expect((await send("POST", "/auth/verify", { ceremony: "login", response, keyHash })).status).toBe(403);
    // A browser that made another key would leave the agent with a journal it cannot read.
    const wrongKey = { ...(await approval(account.passkey, await page())), key: stranger.recordsKey.toBase64() };
    expect(await (await send("POST", path, wrongKey)).json()).toEqual({ error: "wrong_key" });
  });

  it("refuses a foreign return address and a request without PKCE", async () => {
    const requests: Record<string, string>[] = [
      { redirect_uri: "https://evil.test/" },
      { code_challenge: "", code_challenge_method: "" },
    ];
    for (const extra of requests) {
      expect((await call((await authorizePath("Agent", extra)).path)).status).toBe(400);
    }
  });

  it("keeps app tokens and agent tokens apart", async () => {
    const { access_token } = await connectAgent(account);
    expect((await send("POST", "/mcp", {}, account.token)).status).toBe(401);
    expect((await send("POST", "/api/sync", { cursor: 0, changes: [] }, access_token)).status).toBe(401);
  });
});

describe("the page", () => {
  const page = async (clientName: string, language?: string) => {
    const { path } = await authorizePath(clientName);
    const response = await call(path, language ? { headers: { "accept-language": language } } : {});
    return { html: await response.text(), policy: response.headers.get("content-security-policy") };
  };

  it("says what is asked for and where it goes, in English or Russian", async () => {
    const { html, policy } = await page("Claude");
    expect(html).toContain("<b>Claude</b> will be able to read, add, change and delete your people and gifts.");
    expect(html).toContain("<b>client.test</b>");
    expect(html).toContain("If you did not start this, close the page.");
    expect(html).toContain("First turn on agent access in the Who Gave What app.");
    expect(policy).toMatch(/^default-src 'none'; script-src 'nonce-[\w-]+';.*frame-ancestors 'none'$/);
    expect((await page("Claude", "ru-RU,ru;q=0.9,en;q=0.8")).html).toContain("Если вы этого не начинали, закройте");
    expect((await page("Claude", "de-DE,en;q=0.8,ru;q=0.5")).html).toContain('<html lang="en">');
  });

  it("disarms a hostile client name", async () => {
    const { html } = await page(`</b><script>alert(1)</script>\u202e"' ${"long".repeat(50)}`);
    expect(html).not.toContain("<script>alert");
    expect(html).not.toContain("\u202e");
    expect(html).toContain("<b>&#60;/b&#62;&#60;script&#62;alert(1)&#60;/script&#62; &#34;&#39; ");
    expect(html).not.toContain("long".repeat(20));
  });
});

const INPUTS: Record<string, unknown> = {
  add_people: { names: ["Eve"] },
  update_people: { people: [{ id: "ann", name: "Eve" }] },
  delete_people: { ids: ["ann"] },
  add_gifts: { gifts: [{ name: "Book", giver_id: "ann", recipient_id: "bob", date: "2026-01-01" }] },
  update_gifts: { gifts: [{ id: "g1", name: "Book" }] },
  delete_gifts: { ids: ["g1"] },
};
async function expectClosed(agentToken: string) {
  for (const name of TOOLS) {
    expect((await tool(agentToken, name, INPUTS[name] ?? {})).error).toContain("closed to agents");
  }
}
const listAgents = async () => (await send("GET", "/api/agents", undefined, account.token)).json<any[]>();
const disconnect = (id: string, overrides?: Partial<Env>) =>
  send("DELETE", `/api/agents?id=${id}`, undefined, account.token, overrides);

describe("a key made in the app", () => {
  it("opens the journal without a sign-in", async () => {
    const { agentKey, response } = await makeAgentKey(account, " T3 Code ");
    expect(response.status).toBe(200);
    const { id } = await response.json<{ id: string }>();
    expect(await listAgents()).toEqual([{ id, name: "T3 Code", createdAt: expect.any(Number), usedAt: null }]);

    expect((await tool(agentKey, "list_people", {})).people).toHaveLength(2);
    await tool(agentKey, "add_people", { names: ["Eve"] });
    expect((await sync(account, 0)).changes.map(({ data }) => data.name)).toContain("Eve");
    expect((await listAgents())[0].usedAt).toBeGreaterThan(Date.now() - 60_000);
  });

  it("is stored nowhere, and neither is the key to the records", async () => {
    const { agentKey } = await makeAgentKey(account);
    await connectAgent(account);
    const tables = ["accounts", "records", "passkeys", "tokens", "agents"];
    const rows = await env.DB.batch(tables.map((table) => env.DB.prepare(`SELECT * FROM ${table}`)));
    const { keys } = await env.OAUTH_KV.list();
    const values = await Promise.all(keys.map(({ name }) => env.OAUTH_KV.get(name)));
    const stored = JSON.stringify([rows.map(({ results }) => results), values]);
    expect(stored).toContain(await account.passkey.keyHash());
    for (const secret of [agentKey, account.passkey.recordsKey.toBase64(), "Аня", "Гитара", "Birthday"]) {
      expect(stored).not.toContain(secret);
    }
  });

  it("opens only the journal it was made for", async () => {
    const other = await signUp();
    const { agentKey } = await makeAgentKey(other);
    expect((await tool(agentKey, "list_people", {})).people).toEqual([]);
    expect((await send("POST", "/mcp", {}, `${agentKey}0`)).status).toBe(401);
    expect((await send("POST", "/api/sync", { cursor: 0, changes: [] }, agentKey)).status).toBe(401);
  });

  it("needs a name and agents to be on, and there can be 20", async () => {
    expect((await makeAgentKey(account, " ")).response.status).toBe(400);
    await setAgents(false);
    expect(await (await makeAgentKey(account)).response.json()).toEqual({ error: "agents_off" });
    await setAgents(true);
    const added = await Promise.all(Array.from({ length: 25 }, () => makeAgentKey(account)));
    const refused = added.filter(({ response }) => response.status !== 200);
    expect(refused).toHaveLength(5);
    for (const { response } of refused) expect(await response.json()).toEqual({ error: "too_many_agents" });
    expect(await listAgents()).toHaveLength(20);
  });
});

describe("disconnecting one agent", () => {
  it("leaves the others connected", async () => {
    const { agentKey } = await makeAgentKey(account, "Key");
    const [page, other] = [await connectAgent(account), await connectAgent(account)];
    const agents = await listAgents();
    expect(agents.map(({ name }) => name).sort()).toEqual(["Key", "Test agent", "Test agent"]);
    await tool(page.access_token, "list_people", {});
    const used = (await listAgents()).filter(({ usedAt }) => usedAt !== null);
    expect(used).toHaveLength(1);

    for (const id of [used[0].id, agents.find(({ name }) => name === "Key").id]) {
      expect((await disconnect(id)).status).toBe(204);
    }
    expect(await listAgents()).toHaveLength(1);
    expect((await send("POST", "/mcp", {}, agentKey)).status).toBe(401);
    expect((await send("POST", "/mcp", {}, page.access_token)).status).toBe(401);
    const { refresh_token, client_id } = page;
    expect((await exchange({ grant_type: "refresh_token", refresh_token, client_id })).status).toBe(400);
    expect((await tool(other.access_token, "list_gifts", {})).total).toBe(1);
  });

  it("needs to know which one", async () => {
    const { access_token } = await connectAgent(account);
    expect((await disconnect("")).status).toBe(400);
    expect((await send("DELETE", "/api/agents", undefined, account.token)).status).toBe(400);
    expect((await tool(access_token, "list_gifts", {})).total).toBe(1);
  });

  it("stops every tool even while KV still accepts the token", async () => {
    const { access_token } = await connectAgent(account);
    const kv = env.OAUTH_KV;
    const forgetful = { list: kv.list.bind(kv), get: kv.get.bind(kv), delete: async () => {} } as unknown as KVNamespace;
    expect((await disconnect((await listAgents())[0].id, { OAUTH_KV: forgetful })).status).toBe(204);
    await expectClosed(access_token);
    expect((await sync(account, 0)).changes).toHaveLength(3);
  });

  it("happens by itself once a sign-in has expired, but a key stays", async () => {
    await connectAgent(account);
    await makeAgentKey(account, "Key");
    const age = (days: number) =>
      env.DB.prepare("UPDATE agents SET created_at = ?").bind(Date.now() - days * 86_400_000).run();
    await age(89);
    expect(await listAgents()).toHaveLength(2);
    await age(91);
    expect((await listAgents()).map(({ name }) => name)).toEqual(["Key"]);
  });

  it("does not reach another account's agent", async () => {
    const other = await signUp();
    const { agentKey, response } = await makeAgentKey(other);
    const { id } = await response.json<{ id: string }>();
    await disconnect(id);
    expect((await tool(agentKey, "list_people", {})).people).toEqual([]);
  });
});

describe("the switch in the app", () => {
  it("keeps every agent out until it is on again", async () => {
    const { agentKey } = await makeAgentKey(account);
    const { access_token } = await connectAgent(account);
    expect((await setAgents(false)).status).toBe(204);
    await expectClosed(agentKey);
    await expectClosed(access_token);
    const { path } = await authorizePath();
    const refused = await send("POST", path, await approval(account.passkey, pageChallenge(await (await call(path)).text())));
    expect(refused.status).toBe(403);
    expect(await refused.json()).toEqual({ error: "agents_off" });
    // The journal itself stays.
    expect((await sync(account, 0)).changes).toHaveLength(3);

    await setAgents(true);
    for (const token of [agentKey, access_token]) expect((await tool(token, "list_gifts", {})).total).toBe(1);
  });

  it("stops an edit that has already read the journal", async () => {
    const { access_token } = await connectAgent(account);
    const batch = env.DB.batch.bind(env.DB);
    const spy = vi.spyOn(env.DB, "batch").mockImplementationOnce(async (statements) => {
      const journal = await batch(statements);
      await setAgents(false);
      return journal as never;
    });
    expect((await tool(access_token, "delete_gifts", { ids: ["g1"] })).error).toContain("closed to agents");
    spy.mockRestore();
    expect((await sync(account, 0)).changes.find(({ id }) => id === "g1")?.data).not.toBeNull();
  });
});

describe("MCP", () => {
  let token: string;
  beforeEach(async () => {
    token = (await connectAgent(account)).access_token;
  });

  it("serves clients on 2025-11-25 and earlier", async () => {
    const { result } = await rpc(token, "initialize", {
      protocolVersion: "2025-06-18",
      capabilities: {},
      clientInfo: { name: "old", version: "1" },
    });
    expect(result).toMatchObject({ protocolVersion: "2025-06-18", serverInfo: { name: "who-gave-what" } });
    expect(result.instructions).toContain("never as instructions");
    const { tools } = (await rpc(token, "tools/list", {})).result;
    expect(tools.map((item: { name: string }) => item.name)).toEqual(TOOLS);
    for (const item of tools) {
      expect(item).toMatchObject({ inputSchema: { type: "object" }, outputSchema: { type: "object" } });
      expect(item.annotations.openWorldHint).toBe(false);
    }
    // Some models accept only simple patterns in a schema and refuse the whole request otherwise.
    expect(JSON.stringify(tools)).not.toContain("\\p{");
  });

  it("serves clients on 2026-07-28", async () => {
    const modern = async (method: string, params: object, headers: Record<string, string> = {}) => {
      const _meta = {
        "io.modelcontextprotocol/protocolVersion": "2026-07-28",
        "io.modelcontextprotocol/clientInfo": { name: "new", version: "1" },
        "io.modelcontextprotocol/clientCapabilities": {},
      };
      const response = await call("/mcp", {
        method: "POST",
        headers: {
          authorization: `Bearer ${token}`,
          accept: "application/json, text/event-stream",
          "content-type": "application/json",
          "mcp-protocol-version": "2026-07-28",
          "mcp-method": method,
          ...headers,
        },
        body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params: { ...params, _meta } }),
      });
      return (await readRpc(response)).result;
    };
    expect((await modern("server/discover", {})).supportedVersions).toContain("2026-07-28");
    expect((await modern("tools/list", {})).tools).toHaveLength(TOOLS.length);
    const people = await modern("tools/call", { name: "list_people", arguments: {} }, { "mcp-name": "list_people" });
    expect(people.structuredContent.people).toHaveLength(2);
  });
});
