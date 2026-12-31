import { z } from "zod";
import { openSealedKey } from "./cipher";
import type { Env } from "./env";
import { HttpError, sha256 } from "./http";
import { text } from "./journal";

/** What every request of a connected agent carries. `key` opens the account's records, in base64. */
export interface AgentProps {
  accountId: string;
  agentId: string;
  key: string;
}

/** What an OAuth grant remembers in the open: which agent it belongs to. */
interface GrantMetadata {
  agentId: string;
}

export const MAX_AGENT_NAME = 80;
const MAX_AGENTS = 20;
/** How long an OAuth grant lives without use. */
export const GRANT_DAYS = 90;

export const agentKeySchema = z.object({
  name: text(MAX_AGENT_NAME).trim().min(1),
  hash: z.hex().length(64),
  // The nonce, a 32-byte key and the tag.
  sealedKey: z.base64().length(80),
});

/** An agent without a key has nothing to come back with once its grant has expired. */
const removeExpired = (env: Env, accountId: string) =>
  env.DB.prepare("DELETE FROM agents WHERE account_id = ? AND key_hash IS NULL AND coalesce(used_at, created_at) < ?").bind(
    accountId,
    Date.now() - GRANT_DAYS * 86_400_000,
  );

/** Lets an agent in: with a key made in the app, or without one when it signs in through the page. */
export async function addAgent(
  env: Env,
  accountId: string,
  { name, hash = null, sealedKey = null }: { name: string; hash?: string | null; sealedKey?: string | null },
): Promise<string> {
  const id = crypto.randomUUID();
  // The conditions are part of the insertion, so that agents added at the same moment can't get past the limit.
  const [, added, accounts] = await env.DB.batch<{ enabled: number }>([
    removeExpired(env, accountId),
    env.DB.prepare(
      `INSERT INTO agents (id, account_id, name, key_hash, sealed_key, created_at)
       SELECT ?1, id, ?3, ?4, ?5, ?6 FROM accounts
       WHERE id = ?2 AND agents_enabled AND (SELECT count(*) FROM agents WHERE account_id = ?2) < ?7`,
    ).bind(id, accountId, name, hash, sealedKey, Date.now(), MAX_AGENTS),
    env.DB.prepare("SELECT agents_enabled AS enabled FROM accounts WHERE id = ?").bind(accountId),
  ]);
  if (!added.meta.changes) throw new HttpError(403, accounts.results.at(0)?.enabled ? "too_many_agents" : "agents_off");
  return id;
}

/** The agent a key made in the app belongs to. Only the key itself opens the records' key, so neither is ever stored. */
export async function openAgentKey(env: Env, agentKey: string): Promise<AgentProps | null> {
  const agent = await env.DB.prepare(
    "SELECT id, account_id AS accountId, sealed_key AS sealedKey FROM agents WHERE key_hash = ?",
  )
    .bind(await sha256(agentKey))
    .first<{ id: string; accountId: string; sealedKey: string }>();
  if (!agent) return null;
  return { accountId: agent.accountId, agentId: agent.id, key: await openSealedKey(agentKey, agent.sealedKey) };
}

export async function recordUse(env: Env, { agentId }: AgentProps): Promise<void> {
  await env.DB.prepare("UPDATE agents SET used_at = ? WHERE id = ?").bind(Date.now(), agentId).run();
}

export async function listAgents(env: Env, accountId: string) {
  const [, agents] = await env.DB.batch([
    removeExpired(env, accountId),
    env.DB.prepare(
      `SELECT id, name, created_at AS createdAt, used_at AS usedAt FROM agents
       WHERE account_id = ? ORDER BY created_at DESC, id`,
    ).bind(accountId),
  ]);
  return agents.results as { id: string; name: string; createdAt: number; usedAt: number | null }[];
}

/** Takes effect in the database, which every tool call checks: KV can go on accepting a revoked token for a minute. */
export async function removeAgent(env: Env, accountId: string, id: string): Promise<void> {
  await env.DB.prepare("DELETE FROM agents WHERE account_id = ? AND id = ?").bind(accountId, id).run();
  await revokeGrants(env, accountId, id);
}

/** Off keeps every agent out until it is on again. */
export async function setAgentsEnabled(env: Env, accountId: string, enabled: boolean): Promise<void> {
  await env.DB.prepare("UPDATE accounts SET agents_enabled = ? WHERE id = ?").bind(enabled ? 1 : 0, accountId).run();
}

/** Revokes the OAuth grants of one agent, or of all. */
export async function revokeGrants(env: Env, accountId: string, agentId?: string): Promise<void> {
  let cursor: string | undefined;
  do {
    const page = await env.OAUTH_PROVIDER.listUserGrants(accountId, { cursor });
    const grants = page.items.filter(({ metadata }) => agentId === undefined || (metadata as GrantMetadata).agentId === agentId);
    await Promise.all(grants.map((grant) => env.OAUTH_PROVIDER.revokeGrant(grant.id, accountId)));
    cursor = page.cursor;
  } while (cursor);
}
