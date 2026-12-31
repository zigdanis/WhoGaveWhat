import type { Env } from "./env";
import { endSession, type Session } from "./tokens";

/** The number a new agent connection has to carry, or null while agents are off. */
export function agentsEpoch(env: Env, accountId: string): Promise<number | null> {
  return env.DB.prepare("SELECT agents_epoch FROM accounts WHERE id = ? AND agents_enabled = 1")
    .bind(accountId)
    .first<number>("agents_epoch");
}

/**
 * Off takes effect in the database, which every tool call checks. The new epoch keeps old connections out after agents
 * are turned on again, because KV can go on accepting a revoked token for a minute.
 */
export async function setAgentsEnabled(env: Env, accountId: string, enabled: boolean): Promise<void> {
  await env.DB.prepare("UPDATE accounts SET agents_enabled = ?1, agents_epoch = agents_epoch + (?1 = 0) WHERE id = ?2")
    .bind(enabled ? 1 : 0, accountId)
    .run();
  if (!enabled) await revokeGrants(env, accountId);
}

/**
 * Erases everything in one batch except the token of this request, which works only for repeating the deletion. It goes
 * last, so when KV fails halfway the app can send the same request again.
 */
export async function deleteAccount(env: Env, session: Session): Promise<void> {
  const { accountId, tokenHash } = session;
  await env.DB.batch([
    env.DB.prepare("DELETE FROM records WHERE account_id = ?").bind(accountId),
    env.DB.prepare("DELETE FROM passkeys WHERE account_id = ?").bind(accountId),
    env.DB.prepare("DELETE FROM tokens WHERE account_id = ? AND hash <> ?").bind(accountId, tokenHash),
    env.DB.prepare("DELETE FROM accounts WHERE id = ?").bind(accountId),
  ]);
  await revokeGrants(env, accountId);
  await endSession(env, session);
}

async function revokeGrants(env: Env, accountId: string): Promise<void> {
  let cursor: string | undefined;
  do {
    const page = await env.OAUTH_PROVIDER.listUserGrants(accountId, { cursor });
    await Promise.all(page.items.map((grant) => env.OAUTH_PROVIDER.revokeGrant(grant.id, accountId)));
    cursor = page.cursor;
  } while (cursor);
}
