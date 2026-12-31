import { env } from "cloudflare:test";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { connectAgent, deleted, gift, person, signUp, sync, tool, type Account } from "./helpers";

let account: Account;
let cursor: number;
let token: string;
beforeEach(async () => {
  account = await signUp();
  token = (await connectAgent(account)).access_token;
  const records = [person("ann", { name: "Аня" }), person("bob", { name: "Bob" }), gift("g1")];
  ({ cursor } = await sync(account, 0, records, { selfPersonId: "ann" }));
});
const run = (name: string, input: unknown = {}) => tool(token, name, input);
/** What the phone receives after the agent's changes. */
const pull = async () => (await sync(account, cursor)).changes;
const book = { name: "Book", giver_id: "bob", recipient_id: "ann", date: "2026-06-01" };

describe("people", () => {
  it("are listed by name with their gifts and \"me\"", async () => {
    expect(await run("list_people")).toEqual({
      people: [
        { id: "bob", name: "Bob", is_me: false, gifts_given: 0, gifts_received: 1 },
        { id: "ann", name: "Аня", is_me: true, gifts_given: 1, gifts_received: 0 },
      ],
    });
  });

  it("are added once per name", async () => {
    const result = await run("add_people", { names: [" Eve ", "аня", "EVE"] });
    const id = result.people[0].id;
    expect(id).toMatch(/^p[0-9a-f-]{36}$/);
    expect(result).toEqual({
      added: 1,
      people: [
        { id, name: "Eve", added: true },
        { id: "ann", name: "Аня", added: false },
        { id, name: "Eve", added: false },
      ],
    });
    expect(await pull()).toMatchObject([{ id, type: "person", data: { name: "Eve", colorHex: null } }]);
    expect((await run("add_people", { names: ["  "] })).error).toBeTruthy();
  });

  it("are renamed unless the name is taken", async () => {
    const swap = [
      { id: "ann", name: "Bob" },
      { id: "bob", name: "Аня" },
    ];
    expect(await run("update_people", { people: swap })).toEqual({ updated: 2 });
    expect((await pull()).map((change) => [change.id, change.data.name])).toEqual([
      ["ann", "Bob"],
      ["bob", "Аня"],
    ]);
    const taken = await run("update_people", { people: [{ id: "ann", name: "аня" }] });
    expect(taken.error).toContain("already called");
  });

  it("are deleted with their gifts", async () => {
    expect(await run("delete_people", { ids: ["ann"] })).toEqual({ deleted: 1, gifts_deleted: 1 });
    expect(await pull()).toMatchObject([
      { id: "ann", data: null },
      { id: "g1", data: null },
    ]);
    expect((await run("list_gifts")).total).toBe(0);
  });

  it("take along a gift that arrives after they were deleted", async () => {
    await run("delete_people", { ids: ["bob"] });
    await sync(account, cursor, [gift("g2"), gift("g3", { giverId: "g2", recipientId: "ann" })]);
    expect((await run("list_gifts")).total).toBe(0);
    expect((await run("update_gifts", { gifts: [{ id: "g2", name: "Book" }] })).error).toContain("g2");
  });
});

describe("gifts", () => {
  it("are listed newest first, filtered and in pages", async () => {
    await run("add_gifts", {
      gifts: [
        { ...book, date: "2026-07-01" },
        { ...book, name: "Кружка", date: "2025-01-01", occasion: "Новоселье" },
      ],
    });
    const names = async (filter: object) =>
      (await run("list_gifts", filter)).gifts.map((item: { name: string }) => item.name);
    expect(await names({})).toEqual(["Book", "Гитара", "Кружка"]);
    expect(await names({ from: "2025-01-01", to: "2026-05-01" })).toEqual(["Гитара", "Кружка"]);
    expect(await names({ query: "НОВОСЕЛЬЕ" })).toEqual(["Кружка"]);
    expect(await names({ query: "book", person_id: "ann" })).toEqual(["Book"]);
    expect(await run("list_gifts", { limit: 2 })).toMatchObject({ total: 3, next_offset: 2 });
    expect(await run("list_gifts", { limit: 2, offset: 2 })).toMatchObject({
      total: 3,
      gifts: [{ name: "Кружка" }],
      next_offset: null,
    });
    expect((await run("list_gifts", { person_id: "nobody" })).error).toContain("nobody");
  });

  it("are shown with names, IDs and price", async () => {
    expect((await run("list_gifts")).gifts).toEqual([
      {
        id: "g1",
        name: "Гитара",
        emoji: "🎸",
        giver_id: "ann",
        giver_name: "Аня",
        recipient_id: "bob",
        recipient_name: "Bob",
        date: "2026-05-01",
        occasion: "Birthday",
        price: 100,
        currency: "RUB",
        paid_by_me: false,
      },
    ]);
  });

  it("are added by the app's rules", async () => {
    const result = await run("add_gifts", {
      gifts: [
        book,
        { ...book, name: " Watch ", occasion: "new year", price: 50, currency: "USD", emoji: "⌚", paid_by_me: true },
      ],
    });
    expect(result).toMatchObject({
      added: 2,
      skipped: 0,
      gifts: [
        { name: "Book", giver_name: "Bob", occasion: "Just because", price: null, currency: null, added: true },
        { name: "Watch", occasion: "New Year", price: 50, currency: "USD", paid_by_me: true },
      ],
    });
    const [first, second] = (await pull()).sort((a, b) => (a.data.name < b.data.name ? -1 : 1));
    expect(first.id).toMatch(/^g[0-9a-f-]{36}$/);
    // Without a price the gift takes the currency of the latest one.
    expect(first.data).toMatchObject({ emoji: null, emojiPickedByUser: false, value: 0, currency: "RUB" });
    expect(first.data.lastSavedAt).toBe(first.data.createdAt);
    expect(second.data).toMatchObject({ emoji: "⌚", emojiPickedByUser: true, value: 50, currency: "USD" });
  });

  it("are not added twice", async () => {
    const repeated = { name: "гитара", giver_id: "ann", recipient_id: "bob", date: "2026-05-01" };
    const gifts = [repeated, book, book];
    expect(await run("add_gifts", { gifts })).toMatchObject({
      added: 1,
      skipped: 2,
      gifts: [{ id: "g1", added: false }, { added: true }, { added: false }],
    });
    expect(await run("add_gifts", { gifts })).toMatchObject({ added: 0, skipped: 3 });
  });

  it("change only in the given fields", async () => {
    const result = await run("update_gifts", { gifts: [{ id: "g1", name: "Ukulele", occasion: "WEDDING" }] });
    expect(result).toMatchObject({ updated: 1, gifts: [{ name: "Ukulele", occasion: "Wedding", price: 100 }] });
    // The icon was inferred from the old name, so the app has to pick another.
    const [change] = await pull();
    const { lastSavedAt, ...data } = change.data;
    const { lastSavedAt: _, ...before } = gift("g1", { name: "Ukulele", occasion: "Wedding", emoji: null }).data;
    expect(data).toEqual(before);
    expect(lastSavedAt).toBeGreaterThan(Date.now() - 60_000);

    await run("update_gifts", { gifts: [{ id: "g1", emoji: "🎵" }] });
    await run("update_gifts", { gifts: [{ id: "g1", name: "Song", price: 0 }] });
    expect((await pull())[0].data).toMatchObject({ emoji: "🎵", emojiPickedByUser: true, value: 0, currency: "RUB" });
  });

  it("take one to three emoji of any kind", async () => {
    const withEmoji = async (emoji: string) => (await run("update_gifts", { gifts: [{ id: "g1", emoji }] })).error;
    for (const emoji of ["🎁🎸🎂", "👨‍👩‍👧‍👦", "🏳️‍🌈", "🏴󠁧󠁢󠁥󠁮󠁧󠁿", "🇷🇺", "1️⃣", "👍🏽", "❤️"]) expect(await withEmoji(emoji)).toBeUndefined();
    for (const text of ["", " ", "1", "🎁a", "∑", "™", "\u2764", "🎁🎸🎂🎁"]) expect(await withEmoji(text)).toContain("one to three emoji");
  });

  it("are deleted by ID", async () => {
    expect(await run("delete_gifts", { ids: ["g1"] })).toEqual({ deleted: 1 });
    expect(await pull()).toMatchObject([{ id: "g1", data: null }]);
  });

  it("refuse what the app would refuse", async () => {
    for (const fields of [
      { giver_id: "ann" },
      { giver_id: "nobody" },
      { price: 5 },
      { price: 5.5, currency: "USD" },
      { date: "2026-02-30" },
      { emoji: "A" },
      { name: " " },
    ]) {
      expect((await run("add_gifts", { gifts: [book, { ...book, ...fields }] })).error).toBeTruthy();
    }
    expect((await run("update_gifts", { gifts: [{ id: "g1", recipient_id: "ann" }] })).error).toContain("same person");
    expect((await run("update_gifts", { gifts: [{ id: "g1" }] })).error).toBeTruthy();
    expect(await pull()).toEqual([]);
  });
});

it("changes nothing when one ID of a batch is unknown", async () => {
  for (const [name, input] of [
    ["delete_gifts", { ids: ["g1", "g2"] }],
    ["delete_people", { ids: ["ann", "g1"] }],
    ["update_gifts", { gifts: [{ id: "g1", name: "X" }, { id: "g2", name: "X" }] }],
    ["update_people", { people: [{ id: "ann", name: "X" }, { id: "eve", name: "Y" }] }],
  ] as const) {
    expect((await run(name, input)).error).toContain("Nothing was changed");
  }
  expect(await pull()).toEqual([]);
});

it("keeps every one of several edits made at once", async () => {
  const edits = [{ name: "Ukulele" }, { price: 7, currency: "USD" }, { date: "2026-02-03" }];
  const results = await Promise.all([
    ...edits.map((fields) => run("update_gifts", { gifts: [{ id: "g1", ...fields }] })),
    run("add_people", { names: ["Eve"] }),
    run("add_people", { names: ["eve"] }),
    ...Array.from({ length: 5 }, (_, index) => run("add_gifts", { gifts: [{ ...book, name: `Book ${index}` }] })),
  ]);
  expect(results.filter(({ error }) => error)).toEqual([]);
  const changes = await pull();
  expect(changes.filter(({ data }) => data?.name?.startsWith("Book "))).toHaveLength(5);
  expect(changes.find(({ id }) => id === "g1")?.data).toMatchObject({ name: "Ukulele", value: 7, date: "2026-02-03" });
  expect(changes.filter(({ type }) => type === "person")).toHaveLength(1);
});

it("reads the journal twice for an edit, not once for every check", async () => {
  await run("add_gifts", { gifts: Array.from({ length: 300 }, (_, index) => ({ ...book, name: `Gift ${index}` })) });
  const batch = vi.spyOn(env.DB, "batch");
  await run("add_gifts", { gifts: [book] });
  const results = await Promise.all(batch.mock.results.map(({ value }) => value as Promise<D1Result[]>));
  batch.mockRestore();
  expect(results).toHaveLength(2);
  expect(results.flat().reduce((sum, { meta }) => sum + meta.rows_read, 0)).toBeLessThan(700);
});

it("wins over a phone whose clock runs ahead", async () => {
  const future = gift("g1", { name: "From the future" }, Date.now() + 3_600_000);
  await sync(account, cursor, [future]);
  await run("delete_gifts", { ids: ["g1"] });
  expect((await sync(account, cursor, [future])).changes).toEqual([deleted("gift", "g1", future.modifiedAt + 1)]);
});

it("never reaches another account", async () => {
  const other = await signUp();
  const stranger = (await connectAgent(other)).access_token;
  await sync(other, 0, [person("ann", { name: "Other" }), person("zoe"), gift("g1", { name: "Other", recipientId: "zoe" })]);
  const before = await sync(account, 0);

  expect((await tool(stranger, "list_people", {})).people.map((item: { id: string }) => item.id)).toEqual(["ann", "zoe"]);
  expect((await tool(stranger, "list_gifts", { person_id: "bob" })).error).toContain("bob");
  expect((await tool(stranger, "add_gifts", { gifts: [book] })).error).toContain("bob");
  expect((await tool(stranger, "update_people", { people: [{ id: "bob", name: "X" }] })).error).toContain("bob");
  expect((await tool(stranger, "delete_people", { ids: ["bob"] })).error).toContain("bob");
  // The same IDs in both accounts are different records.
  await tool(stranger, "update_gifts", { gifts: [{ id: "g1", name: "Changed" }] });
  await tool(stranger, "delete_gifts", { ids: ["g1"] });
  await tool(stranger, "delete_people", { ids: ["ann"] });
  expect(await sync(account, 0)).toEqual(before);
});

it("handles a batch of 500 gifts", async () => {
  const gifts = Array.from({ length: 500 }, (_, index) => ({ ...book, name: `Gift ${index}` }));
  expect(await run("add_gifts", { gifts })).toMatchObject({ added: 500 });
  expect((await run("add_gifts", { gifts: [...gifts, book] })).error).toBeTruthy();
  expect((await run("list_gifts")).next_offset).toBe(100);
});
