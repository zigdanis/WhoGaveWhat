# Gift journal Worker

A Cloudflare Worker that lets a person's own AI agents (Claude, ChatGPT, Codex and any other MCP client) read and
change their gift journal without opening the app. The journal still lives on the phone and works offline. The Worker
keeps a second copy for people who turned the feature on, and the two copies sync when the app is open.

Address: `https://whogavewhat.zigdanis.workers.dev`. Passkeys are bound to this host for good: renaming the Worker or
the account subdomain makes every existing passkey useless.

## Rules

- **One account per person, no email or name.** An account is a random ID with passkeys. Anyone can create one, up to
  `MAX_ACCOUNTS`.
- **Every query is scoped by `account_id`.** It comes only from a verified token, never from a request field.
- **Photos never leave the phone.** Logs never contain names, gifts, tokens or account IDs.
- **Agents have full access** while access is on, including deleting a person together with their gifts, as the app
  does. Nothing deleted is kept: only the ID stays, so the deletion reaches the phone.

## Storage

D1, one row per person or gift:

`records(account_id, id, type, data, modified_at, revision)`, primary key `(account_id, id)`. `type` is `person` or
`gift` and never changes. `data` is JSON, or null once deleted. `revision` grows within an account with every write, so
a device can ask for what changed since the last one it has seen.

| `type` | `data` |
| --- | --- |
| `person` | `name`, `colorHex` (integer or null) |
| `gift` | `name`, `emoji` (or null), `emojiPickedByUser`, `giverId`, `recipientId`, `paidByYou`, `occasion`, `date` (`YYYY-MM-DD`), `value`, `currency` (`RUB` or `USD`), `createdAt`, `lastSavedAt` (or null) |

Times are whole milliseconds since 1970. IDs are opaque, case-sensitive strings of at most 64 characters; the ones
made here are `p` or `g` followed by a UUID. A null `emoji` or `colorHex` is for the app to fill in. Names and occasions
have at most 2,000 characters (UTF-16 units, `utf16.count` in Swift). An account holds at most 10,000 records, deleted
ones included, and 2 MB of `data`.

`accounts` also holds `self_person_id`, the person marked "This is me", `agents_enabled`, which is on in a new account,
and `agents_epoch`, which grows when agents are turned off and so keeps old connections out for good. `passkeys`,
`challenges` and `tokens` hold the sign-in state; tokens are stored only as SHA-256 hashes. OAuth grants live in the
`OAUTH_KV` namespace.

## App API

| Request | Purpose |
| --- | --- |
| `GET /health` | `ok` |
| `GET /.well-known/apple-app-site-association` | Lets the app use this host's passkeys |
| `POST /auth/options` | `{"ceremony": "register" \| "login"}` → WebAuthn options |
| `POST /auth/verify` | `{"ceremony", "response"}` → `{"token"}`. `register` creates the account |
| `POST /api/sync` | See below |
| `PUT /api/agents` | `{"enabled": bool}` → 204. Off revokes every agent's access; the copy here stays |
| `DELETE /api/session` | Signs this device out → 204 |
| `DELETE /api/account` | Erases the account and everything stored for it → 204. After an error send it again; 401 means it is already gone |

`/api/*` needs `Authorization: Bearer <token>`. Errors are `{"error": "<code>"}`; the app has the texts.

| Status | Codes |
| --- | --- |
| 400 | `invalid_request`; from sync also `unknown_person` and `type_mismatch` |
| 401 | `unauthorized`: sign in again |
| 403 | `bad_passkey` (start again with new options), `unknown_passkey` (its account is gone), `accounts_full` |
| 404 | `not_found` |
| 413 | `too_large` (the request), `journal_full` (the account) |
| 429 | `rate_limited`: 30 sign-in and 120 other requests a minute from one address |
| 500 | `server_error` |

### Sync

Request: `{"cursor": 0, "changes": [{"id", "type", "data", "modifiedAt"}], "selfPersonId"?}`.
Response: `{"cursor": 42, "changes": [...], "selfPersonId": "…"}`.

- `cursor` is the last revision the device has applied; it starts at 0. The response has everything that changed since
  then, the device's own changes included, and the cursor to send next time.
- A deletion is a change with null `data`. Fields that are null can be left out.
- A change is applied if the device has seen the record's current version (`revision <= cursor`), whatever its clock
  says, or if its `modifiedAt` is later than the stored one. Sending the same request again is harmless. A change that
  replaces a later one is stored 1 ms after it, so `modifiedAt` can come back larger than it was sent.
- Send people before the gifts that need them, at most 500 changes and 1 MB at a time. A gift whose giver or recipient
  has been deleted is deleted too. A gift of a person the account has never had is an error, and then nothing in the
  request is applied.
- `selfPersonId` in the request changes who "me" is; null means nobody. Leave it out when it has not changed. The
  response has it only while that person exists, so send it together with the person or later.

## Agents

MCP endpoint: `/mcp`, Streamable HTTP without sessions. It speaks MCP 2026-07-28 and still serves clients on
2025-11-25 and earlier from the same address. Sign-in is OAuth 2.1 with PKCE: the agent opens `/authorize`, the person
uses the passkey they made in the app and allows access. Clients identify themselves with a Client ID Metadata
Document, or with Dynamic Client Registration when they are older. A connection ends after 90 days without use.

| Tool | What it does |
| --- | --- |
| `list_people` | People with their gift counts and who is "me" |
| `add_people` | Adds people; a name already in use returns the existing person |
| `update_people` | Renames people |
| `delete_people` | Deletes people **and all their gifts** |
| `list_gifts` | Gifts, newest first, filtered by dates, person or text, in pages |
| `add_gifts` | Adds gifts; one with the same name, people and date as an existing gift is skipped |
| `update_gifts` | Changes the given fields |
| `delete_gifts` | Deletes gifts |

Changing tools work on batches and are all-or-nothing. If the journal changes while an edit is being planned, the edit
is planned again from the new state, so agents working at the same time do not undo each other. An agent's edit gets a
`modified_at` of `max(now, previous + 1)`, so a phone clock that runs ahead cannot hide it.

## Development

`npm ci`, then `npm run check` for types and tests. The `Journal Worker deploy` workflow applies D1 migrations, deploys
and checks the live Worker. `APPLE_APP_ID`, the team and bundle ID in the association file, is not in this public
repository: the workflow builds it from the `APPLE_TEAM_ID` Actions variable, and `npm run deploy` from the environment
variable of the same name. A deploy without it breaks passkeys in the app.
