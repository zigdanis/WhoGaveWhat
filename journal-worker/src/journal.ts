import { z } from "zod";
import { HttpError } from "./http";

export const MAX_CHANGES = 500;
/** Characters of a name or an occasion, counted as UTF-16 units. */
export const MAX_TEXT = 2000;
export const MAX_ID = 64;
const MAX_RECORDS = 10_000;
const MAX_DATA_BYTES = 2_000_000;

/** Half of a surrogate pair is replaced: Swift cannot decode one, so a single such name would stop the phone's sync. */
export const text = (maxLength: number) =>
  z
    .string()
    .max(maxLength)
    .overwrite((value) => value.toWellFormed());

const id = z.string().min(1).max(MAX_ID);
const timestamp = z.int();

// Swift leaves nil fields out, so a missing value means the same as null.
const personSchema = z.object({
  name: text(MAX_TEXT),
  colorHex: z.int().nullable().default(null),
});
const giftSchema = z
  .object({
    name: text(MAX_TEXT),
    emoji: text(100).nullable().default(null),
    emojiPickedByUser: z.boolean(),
    giverId: id,
    recipientId: id,
    paidByYou: z.boolean(),
    occasion: text(MAX_TEXT),
    date: z.iso.date(),
    value: z.number(),
    currency: z.enum(["RUB", "USD"]),
    createdAt: timestamp,
    lastSavedAt: timestamp.nullable().default(null),
  })
  .refine((gift) => gift.giverId !== gift.recipientId);
const changeSchema = z.discriminatedUnion("type", [
  z.object({ id, type: z.literal("person"), data: personSchema.nullable().default(null), modifiedAt: timestamp }),
  z.object({ id, type: z.literal("gift"), data: giftSchema.nullable().default(null), modifiedAt: timestamp }),
]);
export const syncRequestSchema = z.object({
  cursor: z.int().nonnegative(),
  changes: z.array(changeSchema).max(MAX_CHANGES),
  selfPersonId: id.nullable().optional(),
});

export type Person = z.output<typeof personSchema>;
export type Gift = z.output<typeof giftSchema>;
type Change = z.output<typeof changeSchema>;

const LAST_REVISION = "(SELECT coalesce(max(revision), 0) FROM records WHERE account_id = ?1)";
/** "Me", unless that person has been deleted. */
const SELF_PERSON =
  "(SELECT id FROM records WHERE account_id = ?1 AND id = self_person_id AND type = 'person' AND data IS NOT NULL)";

/** Applies the device's changes and returns the JSON of everything that changed after its cursor. */
export async function sync(
  db: D1Database,
  accountId: string,
  { cursor, changes, selfPersonId }: z.output<typeof syncRequestSchema>,
): Promise<string> {
  const results = await run(db, [
    ...(changes.length ? write(db, accountId, cursor, changes) : []),
    ...(selfPersonId === undefined
      ? []
      : [db.prepare("UPDATE accounts SET self_person_id = ? WHERE id = ?").bind(selfPersonId, accountId)]),
    db
      .prepare(`SELECT ${SELF_PERSON} AS selfPersonId, ${LAST_REVISION} AS cursor FROM accounts WHERE id = ?1`)
      .bind(accountId),
    db
      .prepare("SELECT id, type, data, modified_at FROM records WHERE account_id = ? AND revision > ? ORDER BY revision")
      .bind(accountId, cursor),
  ]);
  const [account] = results.at(-2)!.results as { selfPersonId: string | null; cursor: number }[];
  const rows = results.at(-1)!.results as { id: string; type: string; data: string | null; modified_at: number }[];
  // Stored JSON goes into the response as it is, which saves parsing and printing the whole journal.
  const records = rows.map(
    (row) => `{"id":${JSON.stringify(row.id)},"type":"${row.type}","data":${row.data},"modifiedAt":${row.modified_at}}`,
  );
  return `{"cursor":${account.cursor},"changes":[${records.join()}],"selfPersonId":${JSON.stringify(account.selfPersonId)}}`;
}

/** The statements that apply changes made by someone who has seen the journal up to revision `cursor`. */
function write(db: D1Database, accountId: string, cursor: number, changes: Change[]): D1PreparedStatement[] {
  const json = JSON.stringify(changes);
  const isIn = (json: string) => `id IN (SELECT value ->> 'id' FROM json_each(${json}))`;
  // D1 limits the rows read in a day, so the whole journal is searched for orphans only when a person is deleted.
  const deletesPerson = changes.some(({ type, data }) => type === "person" && !data);
  return [
    // A written record is always later than the one it replaces, so no clock that runs ahead can hide an agent's edit.
    db
      .prepare(
        `INSERT INTO records (account_id, id, type, data, modified_at, revision)
         SELECT ?1, value ->> 'id', value ->> 'type', nullif(value -> 'data', 'null'), value ->> 'modifiedAt',
           ${LAST_REVISION} + 1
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
    // A gift cannot exist without its people.
    db
      .prepare(
        `UPDATE records AS gift SET data = NULL, modified_at = max(?2, modified_at + 1), revision = ${LAST_REVISION} + 1
         WHERE account_id = ?1 AND type = 'gift' AND data IS NOT NULL ${deletesPerson ? "" : `AND ${isIn("?3")}`}
           AND EXISTS (${GIFT_PEOPLE} AND person.data IS NULL)`,
      )
      .bind(accountId, Date.now(), ...(deletesPerson ? [] : [json])),
    refuseWhen(
      db,
      "unknown_person",
      `EXISTS (
         SELECT 1 FROM records AS gift WHERE account_id = ?1 AND ${isIn("?2")} AND type = 'gift' AND data IS NOT NULL
           AND (SELECT count(*) FROM (${GIFT_PEOPLE})) < 2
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
      MAX_DATA_BYTES,
    ),
  ];
}

/** The giver and the recipient of `gift`, as far as the account has them. They are never the same person. */
const GIFT_PEOPLE = `SELECT 1 FROM records AS person
  WHERE person.account_id = ?1 AND person.id IN (gift.data ->> 'giverId', gift.data ->> 'recipientId')
    AND person.type = 'person'`;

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

/** Everything in the account that is not deleted, as of `revision`, read by an agent connected in `epoch`. */
export interface Journal {
  epoch: number;
  revision: number;
  selfPersonId: string | null;
  people: Map<string, Person>;
  gifts: Map<string, Gift>;
}

/** A reason an agent can act on; its message is shown to the agent. */
export class ToolError extends Error {}

/** Reads the journal for an agent, if agents are on and have not been turned off since it was connected. */
export async function loadJournal(db: D1Database, accountId: string, epoch: number): Promise<Journal> {
  const [accounts, records] = await db.batch([
    db
      .prepare(
        `SELECT agents_epoch AS epoch, ${SELF_PERSON} AS selfPersonId, ${LAST_REVISION} AS revision
         FROM accounts WHERE id = ?1 AND agents_enabled = 1 AND agents_epoch = ?2`,
      )
      .bind(accountId, epoch),
    db.prepare("SELECT id, type, data FROM records WHERE account_id = ? AND data IS NOT NULL").bind(accountId),
  ]);
  const account = accounts.results[0] as Omit<Journal, "people" | "gifts"> | undefined;
  if (!account) {
    throw new ToolError(
      "This gift journal is closed to agents. Its owner can turn agent access on in the Who Gave What app and connect the agent again.",
    );
  }
  const journal: Journal = { ...account, people: new Map(), gifts: new Map() };
  for (const row of records.results as { id: string; type: Change["type"]; data: string }[]) {
    if (row.type === "person") journal.people.set(row.id, JSON.parse(row.data) as Person);
    else journal.gifts.set(row.id, JSON.parse(row.data) as Gift);
  }
  return journal;
}

/** What to write for each record; null deletes it. */
export interface Edits {
  people?: Map<string, Person | null>;
  gifts?: Map<string, Gift | null>;
}

/**
 * Saves edits planned from `journal`. False means it has changed or been closed to the agent since: nothing was saved,
 * and it has to be loaded again.
 */
export async function saveEdits(db: D1Database, accountId: string, journal: Journal, edits: Edits): Promise<boolean> {
  const modifiedAt = Date.now();
  const changes: Change[] = [
    ...[...(edits.people ?? [])].map(([id, data]) => ({ id, type: "person" as const, data, modifiedAt })),
    ...[...(edits.gifts ?? [])].map(([id, data]) => ({ id, type: "gift" as const, data, modifiedAt })),
  ];
  if (!changes.length) return true;
  try {
    await run(db, [
      refuseWhen(
        db,
        "stale",
        `${LAST_REVISION} <> ?2
         OR NOT EXISTS (SELECT 1 FROM accounts WHERE id = ?1 AND agents_enabled = 1 AND agents_epoch = ?3)`,
        accountId,
        journal.revision,
        journal.epoch,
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
