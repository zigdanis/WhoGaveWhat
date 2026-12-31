import type { Env } from "./env";
import { endSession, type Session } from "./tokens";

export async function agentsEnabled(env: Env, accountId: string): Promise<boolean> {
  const row = await env.DB.prepare("SELECT 1 FROM accounts WHERE id = ? AND agents_enabled = 1").bind(accountId).first();
  return row !== null;
}

/** Off takes effect with the flag, which every tool call checks; revoking the grants makes it final. */
export async function setAgentsEnabled(env: Env, accountId: string, enabled: boolean): Promise<void> {
  await env.DB.prepare("UPDATE accounts SET agents_enabled = ? WHERE id = ?").bind(enabled ? 1 : 0, accountId).run();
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
