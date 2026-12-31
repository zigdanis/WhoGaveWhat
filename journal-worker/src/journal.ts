import { z } from "zod";
import type { AgentProps } from "./agents";
import { importKey, openRecord, sealRecord, type SealedRecord } from "./cipher";
import { HttpError } from "./http";

export const MAX_CHANGES = 500;
/** Characters of a name or an occasion, counted as UTF-16 units. */
export const MAX_TEXT = 2000;
export const MAX_ID = 64;
const MAX_RECORDS = 10_000;
/** Characters of one encrypted record: two of the longest texts and the rest fit with room to spare. */
const MAX_DATA = 40_000;
const MAX_JOURNAL_BYTES = 4_000_000;

/** Half of a surrogate pair is replaced: Swift cannot decode one, so a single such name would stop the phone's sync. */
export const text = (maxLength: number) =>
  z
    .string()
    .max(maxLength)
    .overwrite((value) => value.toWellFormed());

const id = z.string().min(1).max(MAX_ID);
const changeSchema = z.object({
  id,
  type: z.enum(["person", "gift"]),
  // Swift leaves nil fields out, so a missing value means the same as null.
  data: z.base64().min(1).max(MAX_DATA).nullable().default(null),
  modifiedAt: z.int(),
});
export const syncRequestSchema = z.object({
  cursor: z.int().nonnegative(),
  changes: z.array(changeSchema).max(MAX_CHANGES),
  selfPersonId: id.nullable().optional(),
});

type Change = z.output<typeof changeSchema>;

/** What the encrypted `data` of a person holds. */
export interface Person {
  name: string;
  colorHex: number | null;
}

/** What the encrypted `data` of a gift holds. */
export interface Gift {
  name: string;
  emoji: string | null;
  emojiPickedByUser: boolean;
  giverId: string;
  recipientId: string;
  paidByYou: boolean;
  occasion: string;
  date: string;
  value: number;
  currency: "RUB" | "USD";
  createdAt: number;
  lastSavedAt: number | null;
}

const LAST_REVISION = "(SELECT coalesce(max(revision), 0) FROM records WHERE account_id = ?1)";
/** "Me", unless that person has been deleted. */
const SELF_PERSON =
  "(SELECT id FROM records WHERE account_id = ?1 AND id = self_person_id AND type = 'person' AND data IS NOT NULL)";
/** The account, as long as agents may use it and this one has not been disconnected. */
const ACCOUNT_OPEN_TO_AGENT = `accounts WHERE id = ?1 AND agents_enabled = 1
  AND EXISTS (SELECT 1 FROM agents WHERE agents.id = ?2 AND agents.account_id = ?1)`;

export interface Page {
  cursor: number;
  changes: Change[];
  selfPersonId: string | null;
}

/** Applies the device's changes and returns everything that changed after its cursor. The records stay encrypted. */
export async function sync(
  db: D1Database,
  accountId: string,
  { cursor, changes, selfPersonId }: z.output<typeof syncRequestSchema>,
): Promise<Page> {
  const results = await run(db, [
    ...(changes.length ? write(db, accountId, cursor, changes) : []),
    ...(selfPersonId === undefined
      ? []
      : [db.prepare("UPDATE accounts SET self_person_id = ? WHERE id = ?").bind(selfPersonId, accountId)]),
    db
      .prepare(`SELECT ${SELF_PERSON} AS selfPersonId, ${LAST_REVISION} AS cursor FROM accounts WHERE id = ?1`)
      .bind(accountId),
    db
      .prepare(
        `SELECT id, type, data, modified_at AS modifiedAt FROM records
         WHERE account_id = ? AND revision > ? ORDER BY revision`,
      )
      .bind(accountId, cursor),
  ]);
  const [account] = results.at(-2)!.results as Omit<Page, "changes">[];
  return { ...account, changes: results.at(-1)!.results as Change[] };
}

/** The statements that apply changes made by someone who has seen the journal up to revision `cursor`. */
function write(db: D1Database, accountId: string, cursor: number, changes: Change[]): D1PreparedStatement[] {
  const json = JSON.stringify(changes);
  return [
    // A written record is always later than the one it replaces, so no clock that runs ahead can hide an agent's edit.
    db
      .prepare(
        `INSERT INTO records (account_id, id, type, data, modified_at, revision)
         SELECT ?1, value ->> 'id', value ->> 'type', value ->> 'data', value ->> 'modifiedAt', ${LAST_REVISION} + 1
         FROM json_each(?2) WHERE true
         ON CONFLICT (account_id, id) DO UPDATE SET
           data = excluded.data,
           modified_at = max(excluded.modified_at, records.modified_at + 1),
           revision = excluded.revision
         WHERE records.revision <= ?3 OR excluded.modified_at > records.modified_at`,
      )
      .bind(accountId, json, cursor),
    refuseWhen(
      db,
      "type_mismatch",
      `EXISTS (
         SELECT 1 FROM json_each(?2) CROSS JOIN records ON account_id = ?1 AND records.id = value ->> 'id'
         WHERE records.type <> value ->> 'type'
       )`,
      accountId,
      json,
    ),
    refuseWhen(
      db,
      "journal_full",
      `(SELECT count(*) > ?2 OR total(octet_length(data)) > ?3 FROM records WHERE account_id = ?1)`,
      accountId,
      MAX_RECORDS,
      MAX_JOURNAL_BYTES,
    ),
  ];
}

/** Rolls back the whole batch when `condition` holds. */
function refuseWhen(db: D1Database, reason: string, condition: string, ...values: unknown[]): D1PreparedStatement {
  return db.prepare(`INSERT INTO refusals (${reason}) SELECT 1 WHERE ${condition}`).bind(...values);
}

async function run(db: D1Database, statements: D1PreparedStatement[]): Promise<D1Result[]> {
  try {
    return await db.batch(statements);
  } catch (error) {
    const reason = error instanceof Error && error.message.match(/CHECK constraint failed: (\w+)/)?.[1];
    if (reason) throw new HttpError(reason === "journal_full" ? 413 : 400, reason);
    throw error;
  }
}

/** Everything in the account that is not deleted, as of `revision`. */
export interface Journal {
  revision: number;
  selfPersonId: string | null;
  people: Map<string, Person>;
  gifts: Map<string, Gift>;
}

/** A reason an agent can act on; its message is shown to the agent. */
export class ToolError extends Error {}

/** Reads and decrypts the journal for an agent that is still connected. */
export async function loadJournal(db: D1Database, { accountId, agentId, key }: AgentProps): Promise<Journal> {
  const [accounts, records] = await db.batch([
    db
      .prepare(`SELECT ${SELF_PERSON} AS selfPersonId, ${LAST_REVISION} AS revision FROM ${ACCOUNT_OPEN_TO_AGENT}`)
      .bind(accountId, agentId),
    db.prepare("SELECT id, type, data FROM records WHERE account_id = ? AND data IS NOT NULL").bind(accountId),
  ]);
  const account = accounts.results[0] as Pick<Journal, "revision" | "selfPersonId"> | undefined;
  if (!account) {
    throw new ToolError(
      "This gift journal is closed to agents. Its owner can turn agent access on in the Who Gave What app, or connect this agent again if it was disconnected there.",
    );
  }
  const cryptoKey = await importKey(Uint8Array.fromBase64(key));
  const rows = records.results as unknown as SealedRecord[];
  const opened = await Promise.all(rows.map((row) => openRecord(cryptoKey, row)));
  const journal: Journal = { ...account, people: new Map(), gifts: new Map() };
  // Swift leaves nil fields out.
  const nils = { person: { colorHex: null }, gift: { emoji: null, lastSavedAt: null } };
  rows.forEach(({ id, type }, index) => {
    const record = { ...nils[type], ...(opened[index] as object) };
    if (type === "person") journal.people.set(id, record as Person);
    else journal.gifts.set(id, record as Gift);
  });
  // A gift can arrive after its person was deleted. The phone deletes it when it next syncs.
  for (const [id, { giverId, recipientId }] of journal.gifts) {
    if (!journal.people.has(giverId) || !journal.people.has(recipientId)) journal.gifts.delete(id);
  }
  return journal;
}

/** What to write for each record; null deletes it. */
export interface Edits {
  people?: Map<string, Person | null>;
  gifts?: Map<string, Gift | null>;
}

/**
 * Encrypts and saves edits planned from `journal`. False means it has changed or been closed to the agent since:
 * nothing was saved, and it has to be loaded again.
 */
export async function saveEdits(
  db: D1Database,
  { accountId, agentId, key }: AgentProps,
  journal: Journal,
  edits: Edits,
): Promise<boolean> {
  const modifiedAt = Date.now();
  const cryptoKey = await importKey(Uint8Array.fromBase64(key));
  const seal = (type: Change["type"], records: Map<string, Person | Gift | null> = new Map()) =>
    [...records].map(async ([id, record]): Promise<Change> => {
      return { id, type, data: record && (await sealRecord(cryptoKey, type, id, record)), modifiedAt };
    });
  const changes = await Promise.all([...seal("person", edits.people), ...seal("gift", edits.gifts)]);
  if (!changes.length) return true;
  try {
    await run(db, [
      refuseWhen(
        db,
        "stale",
        `${LAST_REVISION} <> ?3 OR NOT EXISTS (SELECT 1 FROM ${ACCOUNT_OPEN_TO_AGENT})`,
        accountId,
        agentId,
        journal.revision,
      ),
      ...write(db, accountId, journal.revision, changes),
    ]);
    return true;
  } catch (error) {
    if (error instanceof HttpError && error.code === "stale") return false;
    if (error instanceof HttpError && error.code === "journal_full") {
      throw new ToolError("Nothing was changed: the journal has reached its size limit.");
    }
    throw error;
  }
}
