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
- **Records are encrypted before they get here.** The database never has a name, a gift or a key to them, so nobody with
  access to it can read a journal. See [Encryption](#encryption).
- **An agent gets in only through its person:** with their passkey on `/authorize`, or with a key they made in the app.
- **Photos and birthdays never leave the phone.** Logs never contain names, gifts, tokens or account IDs.
- **Agents have full access** while access is on, including deleting a person together with their gifts, as the app
  does. Nothing deleted is kept: only the ID stays, so the deletion reaches the phone.

## Storage

D1, one row per person or gift:

`records(account_id, id, type, data, modified_at, revision)`, primary key `(account_id, id)`. `type` is `person` or
`gift` and never changes. `data` is encrypted JSON, or null once deleted. `revision` grows within an account with every write, so
a device can ask for what changed since the last one it has seen.

| `type` | `data`, once decrypted |
| --- | --- |
| `person` | `name`, `colorHex` (integer or null) |
| `gift` | `name`, `emoji` (or null), `emojiPickedByUser`, `giverId`, `recipientId`, `paidByYou`, `occasion`, `date` (`YYYY-MM-DD`), `value`, `currency` (`RUB` or `USD`), `createdAt`, `lastSavedAt` (or null) |

Times are whole milliseconds since 1970. IDs are opaque, case-sensitive strings of at most 64 characters; the ones
made here are `p` or `g` followed by a UUID. A null `emoji` or `colorHex` is for the app to fill in, and Swift leaves null
fields out. Names and occasions have at most 2,000 characters (UTF-16 units, `utf16.count` in Swift). An account holds at
most 10,000 records, deleted ones included, and 4 MB of `data`.

`accounts` also holds `self_person_id`, the person marked "This is me", and `agents_enabled`, which is on in a new
account. `agents` lists the agents that were let in, at most 20, with the time of the last request. `passkeys`,
`challenges` and `tokens` hold the sign-in state; tokens are stored only as SHA-256 hashes. OAuth grants live in the
`OAUTH_KV` namespace.

### Encryption

The records' key is 32 bytes that only the passkey can give: its secret for the input `whogavewhat` (the WebAuthn PRF
extension), put through HKDF-SHA256 with the info `whogavewhat journal`. The phone derives it at sign-in and keeps it in
the Keychain. The Worker stores only its SHA-256, to refuse a sign-in that would bring another key.

- `data` is base64 of a 12-byte nonce, AES-256-GCM ciphertext and a 16-byte tag. The authenticated data is `type:id`. The
  JSON is padded with spaces to a multiple of 128 bytes, so its size does not show how long a name is.
- An agent that signed in on `/authorize` has the key in the `props` of its OAuth grant, which the library encrypts with
  the agent's token. The page derives the key in the browser, as the app does.
- An agent key made in the app is `whogavewhat_` and 32 random bytes. The Worker gets its SHA-256 and `sealedKey`: the
  records' key encrypted the same way (authenticated data `key`) with HKDF-SHA256 of the agent key and the info
  `whogavewhat agent`.

So the Worker can read a journal only while it answers a request of an agent that brought the key. What it always sees is
how many people and gifts an account has, their random IDs, who is "me" among them, and when they changed. A lost passkey
makes the copy here useless; the journal on the phone stays. The strings and the format can never change without losing
what is stored: `src/cipher.ts` and the app's `JournalCipher.swift` must agree, and their tests share values.

## App API

| Request | Purpose |
| --- | --- |
| `GET /health` | `ok` |
| `GET /.well-known/apple-app-site-association` | Lets the app use this host's passkeys |
| `POST /auth/options` | `{"ceremony": "register" \| "login"}` → WebAuthn options |
| `POST /auth/verify` | `{"ceremony", "response", "keyHash"}` → `{"token"}`. `register` creates the account, and can leave out the hash of the records' key when the new passkey has not given it yet |
| `POST /api/sync` | See below |
| `GET /api/agents` | `[{"id", "name", "createdAt", "usedAt"}]`, newest first; `usedAt` is null before the first request |
| `POST /api/agents` | `{"name", "hash", "sealedKey"}` → `{"id"}`. Lets in an agent with a key made in the app |
| `DELETE /api/agents?id=` | Disconnects one agent for good → 204 |
| `PUT /api/agents` | `{"enabled": bool}` → 204. Off keeps every agent out until it is on again; the copy here stays |
| `DELETE /api/session` | Signs this device out → 204 |
| `DELETE /api/account` | Erases the account and everything stored for it → 204. After an error send it again; 401 means it is already gone |

`/api/*` needs `Authorization: Bearer <token>`. Errors are `{"error": "<code>"}`; the app has the texts.

| Status | Codes |
| --- | --- |
| 400 | `invalid_request`; from sync also `type_mismatch` |
| 401 | `unauthorized`: sign in again |
| 403 | `bad_passkey` (start again with new options), `unknown_passkey` (its account is gone), `wrong_key` (the passkey gave another key than before), `accounts_full`, `agents_off`, `too_many_agents` |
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
- Send at most 500 changes and 1.5 MB at a time, people before the gifts that need them. The Worker cannot see whose a
  gift is, so the app sends the deletion of a person's gifts along with the person's. Agents do not see a gift whose giver
  or recipient is missing.
- `selfPersonId` in the request changes who "me" is; null means nobody. Leave it out when it has not changed. The
  response has it only while that person exists, so send it together with the person or later.

## Agents

MCP endpoint: `/mcp`, Streamable HTTP without sessions. It speaks MCP 2026-07-28 and refuses clients on 2025-11-25 and
earlier; in Codex 0.180 the version has to be turned on with `codex features enable mcp_2026_07_28`. Sign-in is OAuth
2.1 with PKCE: the agent opens `/authorize`, the person uses the passkey they made in the app and allows access. An
agent that cannot open a page, or runs on another computer, sends a key made in the app instead: `Authorization:
Bearer whogavewhat_…`. Clients identify themselves with a Client ID Metadata Document, or with Dynamic Client
Registration when they have none. A connection through the page ends after 90 days without use, and the agent then
leaves the list; a key works until its agent is disconnected in the app.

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
