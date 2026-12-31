import { isoBase64URL, isoCBOR, isoUint8Array } from "@simplewebauthn/server/helpers";
import { createExecutionContext, env, waitOnExecutionContext } from "cloudflare:test";
import { importKey, openRecord, sealRecord } from "../src/cipher";
import type { Env } from "../src/env";
import { sha256 } from "../src/http";
import worker from "../src/index";

const RP_ID = new URL(env.ORIGIN).hostname;
export const REDIRECT = "https://client.test/callback";
export const RESOURCE = `${env.ORIGIN}/mcp`;

type Bytes = Uint8Array<ArrayBuffer>;
const { concat, fromUTF8String } = isoUint8Array;
const digest = async (data: Bytes): Promise<Bytes> => new Uint8Array(await crypto.subtle.digest("SHA-256", data));

export async function call(path: string, init: RequestInit = {}, overrides: Partial<Env> = {}): Promise<Response> {
  const context = createExecutionContext();
  const headers = new Headers(init.headers);
  // Every request comes from its own address, or the tests would hit the rate limits.
  if (!headers.has("cf-connecting-ip")) headers.set("cf-connecting-ip", crypto.randomUUID());
  const request = new Request(new URL(path, env.ORIGIN), { ...init, headers });
  const response = await worker.fetch(request as Parameters<typeof worker.fetch>[0], { ...env, ...overrides }, context);
  await waitOnExecutionContext(context);
  return response;
}

export function send(method: string, path: string, body?: unknown, token?: string, overrides?: Partial<Env>) {
  const init: RequestInit = {
    method,
    headers: {
      "content-type": "application/json",
      accept: "application/json, text/event-stream",
      ...(token && { authorization: `Bearer ${token}` }),
    },
    ...(body !== undefined && { body: JSON.stringify(body) }),
  };
  return call(path, init, overrides);
}

/** A passkey in software instead of Face ID. */
export class TestPasskey {
  /** The records' key, which the app and the page derive from the passkey's secret. */
  readonly recordsKey = crypto.getRandomValues(new Uint8Array(32));

  keyHash = () => sha256(this.recordsKey);

  private constructor(
    private readonly id: Bytes,
    private readonly keys: CryptoKeyPair,
    private userHandle?: string,
  ) {}

  static async create(id: Bytes = crypto.getRandomValues(new Uint8Array(32))): Promise<TestPasskey> {
    const algorithm = { name: "ECDSA", namedCurve: "P-256" };
    return new TestPasskey(id, (await crypto.subtle.generateKey(algorithm, true, ["sign", "verify"])) as CryptoKeyPair);
  }

  /** Another key that claims to be this one. */
  forge = () => TestPasskey.create(this.id);

  async register(options: { challenge: string; user: { id: string } }): Promise<Record<string, unknown>> {
    this.userHandle = options.user.id;
    const raw = new Uint8Array((await crypto.subtle.exportKey("raw", this.keys.publicKey)) as ArrayBuffer);
    const publicKey = isoCBOR.encode(
      new Map<number, number | Uint8Array>([
        [1, 2],
        [3, -7],
        [-1, 1],
        [-2, raw.slice(1, 33)],
        [-3, raw.slice(33, 65)],
      ]) as never,
    );
    const authData = concat([
      await digest(fromUTF8String(RP_ID)),
      new Uint8Array([0x45, 0, 0, 0, 0]),
      new Uint8Array(16),
      new Uint8Array([0, this.id.length]),
      this.id,
      publicKey,
    ]);
    return this.credential({
      clientDataJSON: clientData("webauthn.create", options.challenge, env.ORIGIN),
      attestationObject: isoCBOR.encode(
        new Map<string, unknown>([
          ["fmt", "none"],
          ["attStmt", new Map()],
          ["authData", authData],
        ]) as never,
      ),
    });
  }

  async sign(
    challenge: string,
    { origin = env.ORIGIN, userHandle = this.userHandle }: { origin?: string; userHandle?: string } = {},
  ): Promise<Record<string, unknown>> {
    const clientDataJSON = clientData("webauthn.get", challenge, origin);
    const authenticatorData = concat([await digest(fromUTF8String(RP_ID)), new Uint8Array([0x05, 0, 0, 0, 0])]);
    const signature = await crypto.subtle.sign(
      { name: "ECDSA", hash: "SHA-256" },
      this.keys.privateKey,
      concat([authenticatorData, await digest(clientDataJSON)]),
    );
    const credential = this.credential({
      clientDataJSON,
      authenticatorData,
      signature: derSignature(new Uint8Array(signature)),
    });
    return { ...credential, response: { ...(credential.response as object), userHandle } };
  }

  private credential(response: Record<string, Uint8Array>): Record<string, unknown> {
    const id = isoBase64URL.fromBuffer(this.id);
    const encoded = Object.entries(response).map(([key, value]) => [key, isoBase64URL.fromBuffer(value as Bytes)]);
    return { id, rawId: id, type: "public-key", clientExtensionResults: {}, response: Object.fromEntries(encoded) };
  }
}

function clientData(type: string, challenge: string, origin: string): Bytes {
  return fromUTF8String(JSON.stringify({ type, challenge, origin, crossOrigin: false }));
}

/** WebCrypto returns r and s side by side; WebAuthn expects DER. */
function derSignature(raw: Uint8Array): Uint8Array {
  const integer = (value: Uint8Array) => {
    const trimmed = value.slice(value.findIndex((byte) => byte !== 0));
    const body = trimmed[0] >= 0x80 ? [0, ...trimmed] : [...trimmed];
    return [2, body.length, ...body];
  };
  const body = [...integer(raw.slice(0, 32)), ...integer(raw.slice(32))];
  return Uint8Array.from([0x30, body.length, ...body]);
}

export interface Account {
  passkey: TestPasskey;
  token: string;
}

export async function signUp(): Promise<Account> {
  const passkey = await TestPasskey.create();
  const options = await send("POST", "/auth/options", { ceremony: "register" });
  const response = await passkey.register(await options.json());
  const keyHash = await passkey.keyHash();
  const verified = await send("POST", "/auth/verify", { ceremony: "register", response, keyHash });
  const { token } = await verified.json<{ token: string }>();
  return { passkey, token };
}

const VERIFIER = "v".repeat(64);

export async function authorizePath(clientName = "Test agent", extra: Record<string, string> = {}) {
  const registered = await send("POST", "/oauth/register", {
    client_name: clientName,
    redirect_uris: [REDIRECT],
    token_endpoint_auth_method: "none",
  });
  const { client_id } = await registered.json<{ client_id: string }>();
  const query = new URLSearchParams({
    response_type: "code",
    client_id,
    redirect_uri: REDIRECT,
    state: "state",
    code_challenge: isoBase64URL.fromBuffer(await digest(fromUTF8String(VERIFIER))),
    code_challenge_method: "S256",
    resource: RESOURCE,
    ...extra,
  });
  return { path: `/authorize?${query}`, client_id };
}

export const pageChallenge = (html: string) => html.match(/"challenge":"([^"]+)"/)![1];

export function exchange(fields: Record<string, string>): Promise<Response> {
  return call("/oauth/token", { method: "POST", body: new URLSearchParams({ resource: RESOURCE, ...fields }) });
}

export interface Tokens {
  access_token: string;
  refresh_token: string;
  client_id: string;
}

/** What the page sends when the user allows access. */
export const approval = async (passkey: TestPasskey, challenge: string) => ({
  credential: await passkey.sign(challenge),
  key: passkey.recordsKey.toBase64(),
});

/** Makes an agent key as the app does, and returns it with the server's answer. */
export async function makeAgentKey({ passkey, token }: Account, name = "Test key") {
  const agentKey = `whogavewhat_${crypto.randomUUID()}`;
  const encoder = new TextEncoder();
  const wrapping = await crypto.subtle.deriveBits(
    { name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: encoder.encode("whogavewhat agent") },
    await crypto.subtle.importKey("raw", encoder.encode(agentKey), "HKDF", false, ["deriveBits"]),
    256,
  );
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv, additionalData: encoder.encode("key") },
    await importKey(new Uint8Array(wrapping)),
    passkey.recordsKey,
  );
  const sealedKey = concat([iv, new Uint8Array(sealed)]).toBase64();
  const response = await send("POST", "/api/agents", { name, hash: await sha256(agentKey), sealedKey }, token);
  return { agentKey, response };
}

/** Everything an agent and its user go through to connect. */
export async function connectAgent({ passkey }: Account): Promise<Tokens> {
  const { path, client_id } = await authorizePath();
  const html = await (await call(path)).text();
  const approved = await send("POST", path, await approval(passkey, pageChallenge(html)));
  const { redirectTo } = await approved.json<{ redirectTo: string }>();
  const response = await exchange({
    grant_type: "authorization_code",
    code: new URL(redirectTo).searchParams.get("code")!,
    client_id,
    redirect_uri: REDIRECT,
    code_verifier: VERIFIER,
  });
  return { client_id, ...(await response.json<Omit<Tokens, "client_id">>()) };
}

/** The JSON-RPC answer to an agent's request. */
export async function rpc(
  accessToken: string,
  method: string,
  params: { name?: string; arguments?: unknown } = {},
): Promise<any> {
  const _meta = {
    "io.modelcontextprotocol/protocolVersion": "2026-07-28",
    "io.modelcontextprotocol/clientInfo": { name: "test", version: "1" },
    "io.modelcontextprotocol/clientCapabilities": {},
  };
  const response = await call("/mcp", {
    method: "POST",
    headers: {
      authorization: `Bearer ${accessToken}`,
      accept: "application/json, text/event-stream",
      "content-type": "application/json",
      "mcp-protocol-version": "2026-07-28",
      "mcp-method": method,
      ...(params.name && { "mcp-name": params.name }),
    },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params: { ...params, _meta } }),
  });
  const body = await response.text();
  const event = body.split("\n").find((line) => line.startsWith("data:"));
  return JSON.parse(event ? event.slice(5) : body);
}

/** Calls a tool; `error` is the text the agent would read. */
export async function tool(accessToken: string, name: string, input: unknown): Promise<any> {
  const { result } = await rpc(accessToken, "tools/call", { name, arguments: input });
  return result.isError ? { error: result.content[0].text } : result.structuredContent;
}

export const person = (id: string, fields: Record<string, unknown> = {}, modifiedAt = 1000) => ({
  id,
  type: "person",
  data: { name: id, colorHex: null, ...fields },
  modifiedAt,
});

export const gift = (id: string, fields: Record<string, unknown> = {}, modifiedAt = 1000) => ({
  id,
  type: "gift",
  data: {
    name: "Гитара",
    emoji: "🎸",
    emojiPickedByUser: false,
    giverId: "ann",
    recipientId: "bob",
    paidByYou: false,
    occasion: "Birthday",
    date: "2026-05-01",
    value: 100,
    currency: "RUB",
    createdAt: 1000,
    lastSavedAt: null,
    ...fields,
  },
  modifiedAt,
});

export const deleted = (type: "person" | "gift", id: string, modifiedAt = 2000) => ({ id, type, data: null, modifiedAt });

type Change = Omit<ReturnType<typeof person | typeof gift | typeof deleted>, "type" | "data"> & {
  type: "person" | "gift";
  data: any;
};

export interface Page {
  cursor: number;
  changes: Change[];
  selfPersonId: string | null;
}

/** Encrypts changes as the phone does. */
export async function seal({ passkey }: Account, changes: unknown[]) {
  const key = await importKey(passkey.recordsKey);
  return Promise.all(
    (changes as Change[]).map(async (change) => {
      return { ...change, data: change.data && (await sealRecord(key, change.type, change.id, change.data)) };
    }),
  );
}

export async function sync(account: Account, cursor: number, changes: unknown[] = [], extra: object = {}): Promise<Page> {
  const request = { cursor, changes: await seal(account, changes), ...extra };
  const response = await send("POST", "/api/sync", request, account.token);
  if (!response.ok) throw new Error(`${response.status} ${await response.text()}`);
  const page = await response.json<Page>();
  const key = await importKey(account.passkey.recordsKey);
  for (const change of page.changes) if (change.data) change.data = await openRecord(key, change);
  return page;
}
