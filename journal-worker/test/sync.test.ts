import { env } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { deleted, gift, person, seal, send, signUp, sync, type Account } from "./helpers";

const PEOPLE = [person("ann", { name: "Аня", colorHex: 0x7a5ccb }), person("bob", { name: "Боря" })];

async function journal(): Promise<Account & { cursor: number }> {
  const account = await signUp();
  const { cursor } = await sync(account, 0, [...PEOPLE, gift("g1")]);
  return { ...account, cursor };
}
const refusal = async (account: Account, changes: unknown[]) => {
  const response = await send("POST", "/api/sync", { cursor: 0, changes: await seal(account, changes) }, account.token);
  return `${response.status} ${(await response.json<{ error: string }>()).error}`;
};
const nameOf = async (account: Account, id = "ann") =>
  (await sync(account, 0)).changes.find((change) => change.id === id)?.data?.name;

it("gives another device everything, and then only what is new", async () => {
  const account = await journal();
  const first = await sync(account, 0);
  expect(first.changes).toHaveLength(3);
  expect(first.changes).toEqual(expect.arrayContaining([...PEOPLE, gift("g1")]));
  expect(await sync(account, first.cursor)).toEqual({ cursor: first.cursor, changes: [], selfPersonId: null });

  await sync(account, first.cursor, [person("eve")]);
  expect((await sync(account, first.cursor)).changes).toEqual([person("eve")]);
});

it("accepts a deletion without data, which Swift leaves out when it is nil", async () => {
  const account = await journal();
  await sync(account, 0, [{ id: "g1", type: "gift", modifiedAt: 2000 }]);
  expect((await sync(account, account.cursor)).changes).toEqual([deleted("gift", "g1")]);
});


it("remembers who \"me\" is until told otherwise", async () => {
  const account = await journal();
  expect((await sync(account, 0, [], { selfPersonId: "ann" })).selfPersonId).toBe("ann");
  expect((await sync(account, 0)).selfPersonId).toBe("ann");
  expect((await sync(account, 0, [], { selfPersonId: null })).selfPersonId).toBeNull();
  await sync(account, 0, [], { selfPersonId: "ann" });
  expect((await sync(account, 0, [deleted("person", "ann")])).selfPersonId).toBeNull();
});

describe("a record changed on both sides", () => {
  it("keeps the later change", async () => {
    const account = await journal();
    await sync(account, 0, [person("ann", { name: "Later" }, 3000)]);
    await sync(account, 0, [person("ann", { name: "Earlier" }, 2000)]);
    expect(await nameOf(account)).toBe("Later");
    await sync(account, 0, [person("ann", { name: "Latest" }, 4000)]);
    expect(await nameOf(account)).toBe("Latest");
  });

  it("treats a deletion as any other change", async () => {
    const account = await journal();
    await sync(account, 0, [deleted("gift", "g1", 3000)]);
    await sync(account, 0, [gift("g1", {}, 2000)]);
    expect((await sync(account, account.cursor)).changes).toEqual([deleted("gift", "g1", 3000)]);
    await sync(account, 0, [gift("g1", {}, 4000)]);
    expect((await sync(account, account.cursor)).changes).toEqual([gift("g1", {}, 4000)]);
  });

  it("accepts a change to the version the device has seen, whatever its clock says", async () => {
    const account = await journal();
    const { cursor } = await sync(account, 0, [person("ann", { name: "From the future" }, 9000)]);
    await sync(account, cursor, [person("ann", { name: "Slow clock" }, 10)]);
    expect(await nameOf(account)).toBe("Slow clock");
  });

  it("is not harmed by a repeated request", async () => {
    const account = await journal();
    const changes = [person("ann", { name: "New" }, 10), deleted("gift", "g1", 10)];
    const first = await sync(account, account.cursor, changes);
    expect(await sync(account, account.cursor, changes)).toEqual(first);
    await sync(account, first.cursor, [person("ann", { name: "Newer" }, 5)]);
    await sync(account, account.cursor, changes);
    expect(await nameOf(account)).toBe("Newer");
  });
});

it("refuses the whole request when a record changes its type", async () => {
  const account = await journal();
  expect(await refusal(account, [person("eve"), person("g1", {}, 5000)])).toBe("400 type_mismatch");
  expect((await sync(account, account.cursor)).changes).toEqual([]);
});

it("refuses malformed records", async () => {
  const account = await journal();
  for (const change of [person("x".repeat(65)), { ...person("eve"), type: "photo" }, person("eve", { name: "x".repeat(40_000) })]) {
    expect(await refusal(account, [change])).toBe("400 invalid_request");
  }
  // A phone with an app from before the encryption.
  const plain = { cursor: 0, changes: [person("eve")] };
  expect((await send("POST", "/api/sync", plain, account.token)).status).toBe(400);
  expect(await refusal(account, Array.from({ length: 501 }, (_, index) => person(`p${index}`)))).toBe(
    "400 invalid_request",
  );
});

describe("the size of a journal", () => {
  const fill = (account: Account, count: number, bytes: number) =>
    env.DB.prepare(
      `WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < ?1)
       INSERT INTO records SELECT accounts.id, 'fill' || i, 'person', printf('%.*c', ?2, 'x'), 0, 1
       FROM n, accounts`,
    )
      .bind(count, bytes)
      .run();

  it("is limited to 10,000 records", async () => {
    const account = await signUp();
    await fill(account, 9_999, 1);
    await sync(account, 1, [person("last")]);
    expect(await refusal(account, [person("one more")])).toBe("413 journal_full");
    await sync(account, 2, [deleted("person", "last")]);
  });

  it("is limited to 4 MB", async () => {
    const account = await signUp();
    await fill(account, 100, 39_990);
    expect(await refusal(account, [person("one more", { name: "я".repeat(2000) })])).toBe("413 journal_full");
  });
});

it("keeps accounts apart, even with the same IDs", async () => {
  const [mine, theirs] = [await journal(), await journal()];
  await sync(theirs, theirs.cursor, [deleted("person", "ann")], { selfPersonId: "bob" });

  const { changes, selfPersonId } = await sync(mine, 0);
  expect(changes).toHaveLength(3);
  expect(changes).toEqual(expect.arrayContaining([...PEOPLE, gift("g1")]));
  expect(selfPersonId).toBeNull();
});
