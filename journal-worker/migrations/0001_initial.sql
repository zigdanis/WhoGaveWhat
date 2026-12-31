-- Times are whole milliseconds since 1970.

CREATE TABLE accounts (
  id TEXT PRIMARY KEY,
  self_person_id TEXT,
  agents_enabled INTEGER NOT NULL DEFAULT 1,
  -- Grows when agents are turned off. A connection works only with the number it was made with.
  agents_epoch INTEGER NOT NULL DEFAULT 1,
  created_at INTEGER NOT NULL
);

-- A deleted record keeps only its ID and type, so the deletion reaches every device.
CREATE TABLE records (
  account_id TEXT NOT NULL REFERENCES accounts (id),
  id TEXT NOT NULL,
  type TEXT NOT NULL CHECK (type IN ('person', 'gift')),
  data TEXT,
  modified_at INTEGER NOT NULL,
  revision INTEGER NOT NULL,
  PRIMARY KEY (account_id, id)
) WITHOUT ROWID;
CREATE INDEX records_revision ON records (account_id, revision);

CREATE TABLE passkeys (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts (id),
  public_key BLOB NOT NULL,
  counter INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);

-- account_id is the account a registration will create; other ceremonies have none.
CREATE TABLE challenges (
  challenge TEXT PRIMARY KEY,
  ceremony TEXT NOT NULL CHECK (ceremony IN ('register', 'login', 'authorize')),
  account_id TEXT,
  expires_at INTEGER NOT NULL
);

-- Only hashes are stored. No foreign key: the token that deletes an account outlives it until its grants are gone, so a
-- failed deletion can be repeated.
CREATE TABLE tokens (
  hash TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

-- Always empty. A batch has no way to stop halfway except an error, so a check inside one inserts here when it fails:
-- every row breaks the constraint named after the reason, and the whole batch is rolled back.
CREATE TABLE refusals (
  stale INTEGER CONSTRAINT stale CHECK (stale IS NULL),
  type_mismatch INTEGER CONSTRAINT type_mismatch CHECK (type_mismatch IS NULL),
  unknown_person INTEGER CONSTRAINT unknown_person CHECK (unknown_person IS NULL),
  journal_full INTEGER CONSTRAINT journal_full CHECK (journal_full IS NULL)
);
