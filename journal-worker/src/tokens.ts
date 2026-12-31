import type { Env } from "./env";
import { hex, HttpError, sha256 } from "./http";

/** A signed-in device. */
export interface Session {
  accountId: string;
  tokenHash: string;
}

export async function newToken(env: Env, accountId: string): Promise<{ token: string; save: D1PreparedStatement }> {
  const token = hex(crypto.getRandomValues(new Uint8Array(32)).buffer);
  const save = env.DB.prepare("INSERT INTO tokens (hash, account_id, created_at) VALUES (?, ?, ?)").bind(
    await sha256(token),
    accountId,
    Date.now(),
  );
  return { token, save };
}

/**
 * The session of the request's bearer token. A deleted account has none, except for `evenDeleted`: the token that
 * deleted it can still finish the job.
 */
export async function requireSession(request: Request, env: Env, evenDeleted = false): Promise<Session> {
  const token = request.headers.get("authorization")?.match(/^Bearer (\S+)$/i)?.[1];
  if (!token) throw new HttpError(401, "unauthorized");
  const tokenHash = await sha256(token);
  const row = await env.DB.prepare(
    `SELECT tokens.account_id AS accountId, accounts.id IS NOT NULL AS alive
     FROM tokens LEFT JOIN accounts ON accounts.id = tokens.account_id WHERE tokens.hash = ?`,
  )
    .bind(tokenHash)
    .first<{ accountId: string; alive: number }>();
  if (!row || !(row.alive || evenDeleted)) throw new HttpError(401, "unauthorized");
  return { accountId: row.accountId, tokenHash };
}

export async function endSession(env: Env, session: Session): Promise<void> {
  await env.DB.prepare("DELETE FROM tokens WHERE hash = ?").bind(session.tokenHash).run();
}
