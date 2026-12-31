import type { OAuthHelpers } from "@cloudflare/workers-oauth-provider";

export interface Env {
  DB: D1Database;
  OAUTH_KV: KVNamespace;
  /** Added to every request by the OAuth library. */
  OAUTH_PROVIDER: OAuthHelpers;
  AUTH_LIMIT: RateLimit;
  API_LIMIT: RateLimit;
  /** The Worker's own address. Passkeys are bound to its host for good. */
  ORIGIN: string;
  MAX_ACCOUNTS: string;
  /** Team ID and bundle ID of the app that may use this host's passkeys; passed at deploy time. */
  APPLE_APP_ID: string;
}
