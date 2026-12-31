import { isoBase64URL } from "@simplewebauthn/server/helpers";
import { env } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { call, connectAgent, person, send, signUp, sync, TestPasskey, tool } from "./helpers";

async function challenge(): Promise<string> {
  const response = await send("POST", "/auth/options", { ceremony: "login" });
  return (await response.json<{ challenge: string }>()).challenge;
}
const verify = (response: unknown, ceremony = "login") => send("POST", "/auth/verify", { ceremony, response });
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
    const login = await verify(await account.passkey.sign(await challenge()));
    const { token } = await login.json<{ token: string }>();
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
    const { passkey } = await signUp();
    const options = await (await send("POST", "/auth/options", { ceremony: "register" })).json<any>();
    expect((await verify(await (await passkey.forge()).register(options), "register")).ok).toBe(false);
    expect(await accounts()).toBe(1);
    expect((await verify(await passkey.sign(await challenge()))).status).toBe(200);
  });
});

describe("sign-in", () => {
  it("refuses strangers, forged keys, other sites, other accounts and replays", async () => {
    const { passkey } = await signUp();
    const refused = async (response: unknown) => expect((await verify(response)).status).toBe(403);
    await refused(await (await TestPasskey.create()).sign(await challenge()));
    await refused(await (await passkey.forge()).sign(await challenge()));
    await refused(await passkey.sign(await challenge(), { origin: "https://evil.test" }));
    await refused(await passkey.sign(await challenge(), { userHandle: isoBase64URL.fromUTF8String("someone") }));
    await refused(await passkey.sign("bWFkZS11cA"));

    const response = await passkey.sign(await challenge());
    expect((await verify(response)).status).toBe(200);
    await refused(response);
  });

  it("ends with the session", async () => {
    const { token } = await signUp();
    expect((await send("DELETE", "/api/session", undefined, token)).status).toBe(204);
    expect(await syncStatus(token)).toBe(401);
  });

  it("is required for every app request", async () => {
    for (const [method, path] of [
      ["POST", "/api/sync"],
      ["PUT", "/api/agents"],
      ["DELETE", "/api/session"],
      ["DELETE", "/api/account"],
    ]) {
      expect((await send(method, path, {})).status).toBe(401);
      expect((await send(method, path, {}, "made-up")).status).toBe(401);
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
  const response = await send("POST", "/api/sync", { cursor: 0, changes: [], padding: "x".repeat(1_000_000) }, token);
  expect(response.status).toBe(413);
  expect(await response.json()).toEqual({ error: "too_large" });
});

describe("account deletion", () => {
  const rows = async () => {
    const tables = ["accounts", "records", "passkeys", "tokens"];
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

    expect((await send("DELETE", "/api/account", undefined, account.token)).status).toBe(204);
    expect(await syncStatus(account.token)).toBe(401);
    expect((await verify(await account.passkey.sign(await challenge()))).status).toBe(403);
    expect((await send("POST", "/mcp", {}, agent.access_token)).status).toBe(401);
    expect((await env.OAUTH_KV.list({ prefix: "grant:" })).keys).toEqual([]);
    expect(await rows()).toEqual([1, 1, 1, 1]);
  });

  it("leaves nothing usable when KV fails, and can be repeated", async () => {
    const account = await signUp();
    await sync(account, 0, [person("ann")]);
    const agent = await connectAgent(account);
    const broken = { list: () => Promise.reject(new Error("KV is down")) } as unknown as KVNamespace;
    const remove = (overrides = {}) => send("DELETE", "/api/account", undefined, account.token, overrides);

    expect((await remove({ OAUTH_KV: broken })).status).toBe(500);
    expect(await rows()).toEqual([0, 0, 0, 1]);
    expect(await syncStatus(account.token)).toBe(401);
    expect((await tool(agent.access_token, "list_people", {})).error).toContain("closed to agents");

    expect((await remove()).status).toBe(204);
    expect((await send("POST", "/mcp", {}, agent.access_token)).status).toBe(401);
    expect(await rows()).toEqual([0, 0, 0, 0]);
  });
});
