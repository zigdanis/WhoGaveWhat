import { revokeGrants } from "./agents";
import type { Env } from "./env";
import { endSession, type Session } from "./tokens";

/**
 * Erases everything in one batch except the token of this request, which works only for repeating the deletion. It goes
 * last, so when KV fails halfway the app can send the same request again.
 */
export async function deleteAccount(env: Env, session: Session): Promise<void> {
  const { accountId, tokenHash } = session;
  await env.DB.batch([
    env.DB.prepare("DELETE FROM records WHERE account_id = ?").bind(accountId),
    env.DB.prepare("DELETE FROM agents WHERE account_id = ?").bind(accountId),
    env.DB.prepare("DELETE FROM passkeys WHERE account_id = ?").bind(accountId),
    env.DB.prepare("DELETE FROM tokens WHERE account_id = ? AND hash <> ?").bind(accountId, tokenHash),
    env.DB.prepare("DELETE FROM accounts WHERE id = ?").bind(accountId),
  ]);
  await revokeGrants(env, accountId);
  await endSession(env, session);
}
