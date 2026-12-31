import { isoBase64URL } from "@simplewebauthn/server/helpers";
import { env } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { call, connectAgent, person, send, signUp, sync, TestPasskey, tool, type Account } from "./helpers";

async function challenge(): Promise<string> {
  const response = await send("POST", "/auth/options", { ceremony: "login" });
  return (await response.json<{ challenge: string }>()).challenge;
}
const KEY_HASH = "0".repeat(64);
const verify = (response: unknown, ceremony = "login", keyHash: string | undefined = KEY_HASH) =>
  send("POST", "/auth/verify", { ceremony, response, keyHash });
const login = async ({ passkey }: Account) =>
  verify(await passkey.sign(await challenge()), "login", await passkey.keyHash());
const accounts = () => env.DB.prepare("SELECT count(*) AS count FROM accounts").first<number>("count");
const syncStatus = async (token?: string) => (await send("POST", "/api/sync", { cursor: 0, changes: [] }, token)).status;

it("lets the app use this host's passkeys", async () => {
  const response = await call("/.well-known/apple-app-site-association");
  expect(response.headers.get("content-type")).toContain("application/json");
  expect(await response.json()).toEqual({ webcredentials: { apps: ["TESTTEAM01.pro.ziganshin.WhoGaveWhat"] } });
  expect(await (await call("/health")).text()).toBe("ok");
});

describe("registration", () => {
  it("creates an account whose passkey signs in to the same journal", async () => {
    const account = await signUp();
    await sync(account, 0, [person("ann")]);
    const { token } = await (await login(account)).json<{ token: string }>();
    expect((await sync({ ...account, token }, 0)).changes).toEqual([person("ann")]);
  });

  it("accepts a challenge once", async () => {
    const options = await (await send("POST", "/auth/options", { ceremony: "register" })).json<any>();
    const response = await (await TestPasskey.create()).register(options);
    expect((await verify(response, "register")).status).toBe(200);
    expect((await verify(response, "register")).status).toBe(403);
    expect(await accounts()).toBe(1);
  });

  it("stops at the account cap, even for challenges handed out before it was reached", async () => {
    const limited = (body: unknown, path = "/auth/options") =>
      send("POST", path, body, undefined, { MAX_ACCOUNTS: "1" });
    const options = await (await limited({ ceremony: "register" })).json<any>();
    await signUp();
    const response = await (await TestPasskey.create()).register(options);
    for (const refused of [
      await limited({ ceremony: "register", response }, "/auth/verify"),
      await limited({ ceremony: "register" }),
    ]) {
      expect(refused.status).toBe(403);
      expect(await refused.json()).toEqual({ error: "accounts_full" });
    }
    expect(await accounts()).toBe(1);
  });

  it("never moves a registered credential to another account", async () => {
    const account = await signUp();
    const options = await (await send("POST", "/auth/options", { ceremony: "register" })).json<any>();
    expect((await verify(await (await account.passkey.forge()).register(options), "register")).ok).toBe(false);
    expect(await accounts()).toBe(1);
    expect((await login(account)).status).toBe(200);
  });
});

describe("the key the records are encrypted with", () => {
  it("is the same at every sign-in", async () => {
    const { passkey } = await signUp();
    const refused = await verify(await passkey.sign(await challenge()));
    expect(refused.status).toBe(403);
    expect(await refused.json()).toEqual({ error: "wrong_key" });
    expect((await verify(await passkey.sign(await challenge()), "login", "")).status).toBe(400);
  });

  it("can come with the first sign-in instead of the registration", async () => {
    const options = await (await send("POST", "/auth/options", { ceremony: "register" })).json<any>();
    const passkey = await TestPasskey.create();
    const response = await passkey.register(options);
    expect((await send("POST", "/auth/verify", { ceremony: "register", response })).status).toBe(200);
    expect((await login({ passkey, token: "" })).status).toBe(200);
    expect((await verify(await passkey.sign(await challenge()))).status).toBe(403);
  });
});

describe("sign-in", () => {
  it("refuses strangers, forged keys, other sites, other accounts and replays", async () => {
    const { passkey } = await signUp();
    // With the right key, so that only the passkey's answer can be what is refused.
    const refused = async (response: unknown) => {
      const answer = await verify(response, "login", await passkey.keyHash());
      expect(answer.status).toBe(403);
      expect(await answer.json()).not.toEqual({ error: "wrong_key" });
    };
    await refused(await (await TestPasskey.create()).sign(await challenge()));
    await refused(await (await passkey.forge()).sign(await challenge()));
    await refused(await passkey.sign(await challenge(), { origin: "https://evil.test" }));
    await refused(await passkey.sign(await challenge(), { userHandle: isoBase64URL.fromUTF8String("someone") }));
    await refused(await passkey.sign("bWFkZS11cA"));

    const response = await passkey.sign(await challenge());
    expect((await verify(response, "login", await passkey.keyHash())).status).toBe(200);
    expect((await verify(response, "login", await passkey.keyHash())).status).toBe(403);
  });

  it("ends with the session", async () => {
    const { token } = await signUp();
    expect((await send("DELETE", "/api/session", undefined, token)).status).toBe(204);
    expect(await syncStatus(token)).toBe(401);
  });

  it("is required for every app request", async () => {
    for (const [method, path] of [
      ["POST", "/api/sync"],
      ["GET", "/api/agents"],
      ["POST", "/api/agents"],
      ["PUT", "/api/agents"],
      ["DELETE", "/api/agents"],
      ["DELETE", "/api/session"],
      ["DELETE", "/api/account"],
    ]) {
      const body = method === "GET" ? undefined : {};
      expect((await send(method, path, body)).status).toBe(401);
      expect((await send(method, path, body, "made-up")).status).toBe(401);
    }
  });
});

it("limits requests from one address", async () => {
  const headers = { "cf-connecting-ip": "203.0.113.1" };
  const statuses = async (path: string, count: number) => {
    const responses = Array.from({ length: count }, () => call(path, { method: "POST", headers, body: "{}" }));
    return new Set((await Promise.all(responses)).map((response) => response.status));
  };
  expect(await statuses("/auth/options", 40)).toEqual(new Set([400, 429]));
  expect(await statuses("/api/sync", 130)).toEqual(new Set([401, 429]));
});

it("stops reading a body that is over the limit", async () => {
  const { token } = await signUp();
  const response = await send("POST", "/api/sync", { cursor: 0, changes: [], padding: "x".repeat(1_500_000) }, token);
  expect(response.status).toBe(413);
  expect(await response.json()).toEqual({ error: "too_large" });
});

describe("account deletion", () => {
  const rows = async () => {
    const tables = ["accounts", "records", "passkeys", "tokens", "agents"];
    const counts = await env.DB.batch<{ count: number }>(
      tables.map((table) => env.DB.prepare(`SELECT count(*) AS count FROM ${table}`)),
    );
    return counts.map((result) => result.results[0].count);
  };

  it("erases everything of that account and nothing of others", async () => {
    const [account, other] = [await signUp(), await signUp()];
    await sync(account, 0, [person("ann")]);
    await sync(other, 0, [person("ann")]);
    const agent = await connectAgent(account);
    await connectAgent(other);

    expect((await send("DELETE", "/api/account", undefined, account.token)).status).toBe(204);
    expect(await syncStatus(account.token)).toBe(401);
    expect((await login(account)).status).toBe(403);
    expect((await send("POST", "/mcp", {}, agent.access_token)).status).toBe(401);
    expect((await env.OAUTH_KV.list({ prefix: "grant:" })).keys).toHaveLength(1);
    expect(await rows()).toEqual([1, 1, 1, 1, 1]);
  });

  it("leaves nothing usable when KV fails, and can be repeated", async () => {
    const account = await signUp();
    await sync(account, 0, [person("ann")]);
    const agent = await connectAgent(account);
    const broken = { list: () => Promise.reject(new Error("KV is down")) } as unknown as KVNamespace;
    const remove = (overrides = {}) => send("DELETE", "/api/account", undefined, account.token, overrides);

    expect((await remove({ OAUTH_KV: broken })).status).toBe(500);
    expect(await rows()).toEqual([0, 0, 0, 1, 0]);
    expect(await syncStatus(account.token)).toBe(401);
    expect((await tool(agent.access_token, "list_people", {})).error).toContain("closed to agents");

    expect((await remove()).status).toBe(204);
    expect((await send("POST", "/mcp", {}, agent.access_token)).status).toBe(401);
    expect(await rows()).toEqual([0, 0, 0, 0, 0]);
  });
});
