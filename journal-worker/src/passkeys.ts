import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
  type AuthenticationResponseJSON,
  type PublicKeyCredentialCreationOptionsJSON,
  type PublicKeyCredentialRequestOptionsJSON,
  type RegistrationResponseJSON,
} from "@simplewebauthn/server";
import { isoBase64URL, isoUint8Array } from "@simplewebauthn/server/helpers";
import type { Env } from "./env";
import { HttpError } from "./http";
import { newToken } from "./tokens";

/** Signing in to the app and approving an agent are separate, so an answer to one is worthless for the other. */
type Ceremony = "register" | "login" | "authorize";

const CHALLENGE_TTL = 10 * 60_000;
const ALGORITHMS = [-7, -257];
const NAME = "Who Gave What";
const HAS_ROOM = "(SELECT count(*) FROM accounts) < ?";

const badPasskey = () => new HttpError(403, "bad_passkey");
const accountsFull = () => new HttpError(403, "accounts_full");

export async function registrationOptions(env: Env): Promise<PublicKeyCredentialCreationOptionsJSON> {
  // Checked again when the account is created; here it saves the person a passkey that opens nothing.
  if (!(await env.DB.prepare(`SELECT 1 WHERE ${HAS_ROOM}`).bind(Number(env.MAX_ACCOUNTS)).first())) throw accountsFull();
  const accountId = crypto.randomUUID();
  const options = await generateRegistrationOptions({
    rpName: NAME,
    rpID: new URL(env.ORIGIN).hostname,
    userID: isoUint8Array.fromUTF8String(accountId),
    userName: NAME,
    userDisplayName: NAME,
    attestationType: "none",
    supportedAlgorithmIDs: ALGORITHMS,
    authenticatorSelection: { residentKey: "required", userVerification: "required" },
  });
  await saveChallenge(env, options.challenge, "register", accountId);
  return options;
}

export async function loginOptions(
  env: Env,
  ceremony: "login" | "authorize",
): Promise<PublicKeyCredentialRequestOptionsJSON> {
  const options = await generateAuthenticationOptions({
    rpID: new URL(env.ORIGIN).hostname,
    userVerification: "required",
  });
  await saveChallenge(env, options.challenge, ceremony, null);
  return options;
}

/**
 * Creates the account with its first passkey and signs the device in, all or nothing. A passkey that does not give the
 * records' key while it is being made gives it at the next sign-in, and `keyHash` is null until then.
 */
export async function register(
  env: Env,
  response: RegistrationResponseJSON,
  keyHash: string | null,
): Promise<string> {
  const challenge = challengeCheck(env, "register");
  const verified = await verifyRegistrationResponse({
    response,
    ...challenge.expectations,
    supportedAlgorithmIDs: ALGORITHMS,
  }).catch(() => null);
  const accountId = challenge.accountId();
  if (!verified?.verified || !accountId) throw badPasskey();

  const { credential } = verified.registrationInfo;
  const now = Date.now();
  const { token, save } = await newToken(env, accountId);
  try {
    await env.DB.batch([
      env.DB.prepare(`INSERT INTO accounts (id, created_at) SELECT ?, ? WHERE ${HAS_ROOM}`).bind(
        accountId,
        now,
        Number(env.MAX_ACCOUNTS),
      ),
      env.DB.prepare(
        "INSERT INTO passkeys (id, account_id, public_key, counter, key_hash, created_at) VALUES (?, ?, ?, ?, ?, ?)",
      ).bind(credential.id, accountId, credential.publicKey, credential.counter, keyHash, now),
      save,
    ]);
  } catch (error) {
    // Without room there is no account for the passkey to belong to, and the whole batch is rolled back.
    if (error instanceof Error && error.message.includes("FOREIGN KEY constraint failed")) throw accountsFull();
    throw error;
  }
  return token;
}

export async function login(env: Env, response: AuthenticationResponseJSON, keyHash: string): Promise<string> {
  const { token, save } = await newToken(env, await authenticate(env, response, "login", keyHash));
  await save.run();
  return token;
}

/**
 * The account whose passkey signed the response. The key that came with it has to be the one the account's records are
 * encrypted with, or the journal would end up with records that cannot be read together.
 */
export async function authenticate(
  env: Env,
  response: AuthenticationResponseJSON,
  ceremony: "login" | "authorize",
  keyHash: string,
): Promise<string> {
  const passkey = await env.DB.prepare(
    "SELECT account_id AS accountId, public_key AS publicKey, counter FROM passkeys WHERE id = ?",
  )
    .bind(response.id)
    .first<{ accountId: string; publicKey: ArrayBuffer; counter: number }>();
  if (!passkey) throw new HttpError(403, "unknown_passkey");

  const verified = await verifyAuthenticationResponse({
    response,
    ...challengeCheck(env, ceremony).expectations,
    credential: { id: response.id, publicKey: new Uint8Array(passkey.publicKey), counter: passkey.counter },
  }).catch(() => null);
  const { userHandle } = response.response;
  if (!verified?.verified || (userHandle && userHandle !== isoBase64URL.fromUTF8String(passkey.accountId))) {
    throw badPasskey();
  }

  const savedHash = await env.DB.prepare(
    "UPDATE passkeys SET counter = ?, key_hash = coalesce(key_hash, ?) WHERE id = ? RETURNING key_hash",
  )
    .bind(verified.authenticationInfo.newCounter, keyHash, response.id)
    .first<string>("key_hash");
  if (savedHash !== keyHash) throw new HttpError(403, "wrong_key");
  return passkey.accountId;
}

/** What a response must match. Checking the challenge uses it up, so the same response never works twice. */
function challengeCheck(env: Env, ceremony: Ceremony) {
  let accountId: string | null = null;
  return {
    /** The account the used challenge was made for. */
    accountId: () => accountId,
    expectations: {
      expectedOrigin: env.ORIGIN,
      expectedRPID: new URL(env.ORIGIN).hostname,
      requireUserVerification: true,
      expectedChallenge: async (challenge: string) => {
        const row = await env.DB.prepare(
          `DELETE FROM challenges WHERE challenge = ? AND ceremony = ? AND expires_at > ?
           RETURNING account_id AS accountId`,
        )
          .bind(challenge, ceremony, Date.now())
          .first<{ accountId: string | null }>();
        accountId = row?.accountId ?? null;
        return row !== null;
      },
    },
  };
}

async function saveChallenge(
  env: Env,
  challenge: string,
  ceremony: Ceremony,
  accountId: string | null,
): Promise<void> {
  const now = Date.now();
  await env.DB.batch([
    env.DB.prepare("DELETE FROM challenges WHERE expires_at <= ?").bind(now),
    env.DB.prepare("INSERT INTO challenges (challenge, ceremony, account_id, expires_at) VALUES (?, ?, ?, ?)").bind(
      challenge,
      ceremony,
      accountId,
      now + CHALLENGE_TTL,
    ),
  ]);
}
