-- The phone now encrypts records before it sends them. What is here cannot be encrypted without it, so everyone starts
-- over with a new passkey; the journal itself is on the phone.
DELETE FROM records;
DELETE FROM passkeys;
DELETE FROM tokens;
DELETE FROM accounts;

ALTER TABLE accounts DROP COLUMN agents_epoch;

-- SHA-256 of the key the records are encrypted with, which only the passkey can give. Null until the first sign-in that
-- brings the key.
ALTER TABLE passkeys ADD COLUMN key_hash TEXT;

-- Agents that may use the journal. One with a key made in the app has key_hash, the key's SHA-256, and sealed_key, the
-- records' key encrypted with the agent's own; the others have an OAuth grant in KV, which names the agent.
CREATE TABLE agents (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts (id),
  name TEXT NOT NULL,
  key_hash TEXT UNIQUE,
  sealed_key TEXT,
  created_at INTEGER NOT NULL,
  used_at INTEGER
);
CREATE INDEX agents_account ON agents (account_id);

-- The server no longer sees which people a gift has, so that check is gone.
DROP TABLE refusals;
CREATE TABLE refusals (
  stale INTEGER CONSTRAINT stale CHECK (stale IS NULL),
  type_mismatch INTEGER CONSTRAINT type_mismatch CHECK (type_mismatch IS NULL),
  journal_full INTEGER CONSTRAINT journal_full CHECK (journal_full IS NULL)
);
