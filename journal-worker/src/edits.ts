import { ToolError, type Gift, type Journal, type Person } from "./journal";

/** What agents may do to a journal, by the same rules as the app. The functions plan edits and write nothing. */

type Currency = Gift["currency"];

export interface NewGift {
  name: string;
  giver_id: string;
  recipient_id: string;
  date: string;
  paid_by_me?: boolean;
  price?: number;
  currency?: Currency;
  occasion?: string;
  emoji?: string;
}
export type GiftEdit = { id: string; emoji?: string | null } & Partial<Omit<NewGift, "emoji">>;

export interface GiftFilter {
  from?: string;
  to?: string;
  person_id?: string;
  query?: string;
  limit: number;
  offset: number;
}

const FALLBACK_OCCASION = "Just because";
/** Stored in English in every language of the app, which translates them on screen. */
export const OCCASIONS = [
  "Birthday",
  "New Year",
  "Wedding",
  "Anniversary",
  "Graduation",
  "Housewarming",
  FALLBACK_OCCASION,
];

/** Names and occasions that differ only in letter case are the same, as in the app. */
const fold = (value: string) => value.trim().normalize("NFC").toLowerCase();
const giftKey = (gift: Gift) => JSON.stringify([fold(gift.name), gift.giverId, gift.recipientId, gift.date]);

export function listPeople(journal: Journal) {
  const given = new Map<string, number>();
  const received = new Map<string, number>();
  for (const gift of journal.gifts.values()) {
    given.set(gift.giverId, (given.get(gift.giverId) ?? 0) + 1);
    received.set(gift.recipientId, (received.get(gift.recipientId) ?? 0) + 1);
  }
  const people = [...journal.people].map(([id, person]) => ({
    id,
    name: person.name,
    is_me: id === journal.selfPersonId,
    gifts_given: given.get(id) ?? 0,
    gifts_received: received.get(id) ?? 0,
  }));
  return { people: people.sort((a, b) => (fold(a.name) < fold(b.name) ? -1 : 1)) };
}

export function addPeople(journal: Journal, names: string[]) {
  const ids = new Map([...journal.people].map(([id, person]) => [fold(person.name), id]));
  const edits = new Map<string, Person>();
  const people = names.map((name) => {
    const existing = ids.get(fold(name));
    if (existing) return { id: existing, name: (journal.people.get(existing) ?? edits.get(existing))!.name, added: false };
    const id = `p${crypto.randomUUID()}`;
    ids.set(fold(name), id);
    edits.set(id, { name, colorHex: null });
    return { id, name, added: true };
  });
  return { edits: { people: edits }, result: { added: edits.size, people } };
}

export function updatePeople(journal: Journal, renames: { id: string; name: string }[]) {
  requireKnown("people", journal.people, renames.map((rename) => rename.id));
  const names = new Map(renames.map(({ id, name }) => [id, name]));
  // Compared after all the renames, so two people can swap names.
  const owners = new Map<string, string>();
  for (const [id, person] of journal.people) if (!names.has(id)) owners.set(fold(person.name), id);
  for (const [id, name] of names) {
    if (owners.has(fold(name))) throw refused(`Another person is already called "${name}".`);
    owners.set(fold(name), id);
  }
  const edits = new Map([...names].map(([id, name]) => [id, { ...journal.people.get(id)!, name }]));
  return { edits: { people: edits }, result: { updated: edits.size } };
}

/** A gift cannot exist without its people, so theirs go too. */
export function deletePeople(journal: Journal, ids: string[]) {
  requireKnown("people", journal.people, ids);
  const people = new Map(ids.map((id) => [id, null]));
  const gifts = new Map<string, null>();
  for (const [id, gift] of journal.gifts) {
    if (people.has(gift.giverId) || people.has(gift.recipientId)) gifts.set(id, null);
  }
  return { edits: { people, gifts }, result: { deleted: people.size, gifts_deleted: gifts.size } };
}

export function listGifts(journal: Journal, filter: GiftFilter) {
  if (filter.person_id !== undefined) requireKnown("people", journal.people, [filter.person_id]);
  const query = filter.query && fold(filter.query);
  const found = [...journal.gifts].filter(
    ([, gift]) =>
      (filter.from === undefined || gift.date >= filter.from) &&
      (filter.to === undefined || gift.date <= filter.to) &&
      (filter.person_id === undefined || gift.giverId === filter.person_id || gift.recipientId === filter.person_id) &&
      (!query || fold(gift.name).includes(query) || fold(gift.occasion).includes(query)),
  );
  found.sort(([idA, a], [idB, b]) => {
    if (a.date !== b.date) return a.date > b.date ? -1 : 1;
    return b.createdAt - a.createdAt || (idA > idB ? -1 : 1);
  });
  const end = filter.offset + filter.limit;
  return {
    total: found.length,
    gifts: found.slice(filter.offset, end).map(([id, gift]) => describe(journal, id, gift)),
    next_offset: end < found.length ? end : null,
  };
}

export function addGifts(journal: Journal, gifts: NewGift[]) {
  const occasion = occasionNames(journal);
  const currency = latestCurrency(journal);
  const now = Date.now();
  const existing = new Map([...journal.gifts].map(([id, gift]) => [giftKey(gift), { id, gift }]));
  const edits = new Map<string, Gift>();
  const described = gifts.map((input) => {
    const gift: Gift = {
      name: input.name,
      emoji: input.emoji ?? null,
      emojiPickedByUser: input.emoji !== undefined,
      giverId: input.giver_id,
      recipientId: input.recipient_id,
      paidByYou: input.paid_by_me ?? false,
      occasion: occasion(input.occasion ?? ""),
      date: input.date,
      value: input.price ?? 0,
      currency: input.currency ?? currency,
      createdAt: now,
      lastSavedAt: now,
    };
    requireTwoPeople(journal, gift);
    const same = existing.get(giftKey(gift));
    if (same) return { ...describe(journal, same.id, same.gift), added: false };
    const id = `g${crypto.randomUUID()}`;
    existing.set(giftKey(gift), { id, gift });
    edits.set(id, gift);
    return { ...describe(journal, id, gift), added: true };
  });
  return {
    edits: { gifts: edits },
    result: { added: edits.size, skipped: gifts.length - edits.size, gifts: described },
  };
}

export function updateGifts(journal: Journal, changes: GiftEdit[]) {
  requireKnown("gifts", journal.gifts, changes.map((change) => change.id));
  const occasion = occasionNames(journal);
  const now = Date.now();
  const edits = new Map<string, Gift>();
  for (const change of changes) {
    const gift = { ...(edits.get(change.id) ?? journal.gifts.get(change.id)!), lastSavedAt: now };
    if (change.name !== undefined) {
      // An icon inferred from the old name does not fit the new one; the app infers another.
      if (change.name !== gift.name.trim() && !gift.emojiPickedByUser) gift.emoji = null;
      gift.name = change.name;
    }
    if (change.emoji !== undefined) {
      gift.emoji = change.emoji;
      gift.emojiPickedByUser = change.emoji !== null;
    }
    gift.giverId = change.giver_id ?? gift.giverId;
    gift.recipientId = change.recipient_id ?? gift.recipientId;
    gift.date = change.date ?? gift.date;
    gift.paidByYou = change.paid_by_me ?? gift.paidByYou;
    gift.value = change.price ?? gift.value;
    gift.currency = change.currency ?? gift.currency;
    if (change.occasion !== undefined) gift.occasion = occasion(change.occasion);
    requireTwoPeople(journal, gift);
    edits.set(change.id, gift);
  }
  return {
    edits: { gifts: edits },
    result: { updated: edits.size, gifts: [...edits].map(([id, gift]) => describe(journal, id, gift)) },
  };
}

export function deleteGifts(journal: Journal, ids: string[]) {
  requireKnown("gifts", journal.gifts, ids);
  const gifts = new Map(ids.map((id) => [id, null]));
  return { edits: { gifts }, result: { deleted: gifts.size } };
}

function describe(journal: Journal, id: string, gift: Gift) {
  // The app saves "no price" as zero, and its currency then means nothing.
  const priced = gift.value !== 0;
  return {
    id,
    name: gift.name,
    emoji: gift.emoji,
    giver_id: gift.giverId,
    giver_name: journal.people.get(gift.giverId)?.name ?? "",
    recipient_id: gift.recipientId,
    recipient_name: journal.people.get(gift.recipientId)?.name ?? "",
    date: gift.date,
    occasion: gift.occasion,
    price: priced ? gift.value : null,
    currency: priced ? gift.currency : null,
    paid_by_me: gift.paidByYou,
  };
}

/** Finds an occasion as the journal spells it: built in, used by another gift, or new. */
function occasionNames(journal: Journal): (name: string) => string {
  const names = new Map<string, string>();
  for (const name of [...OCCASIONS, ...[...journal.gifts.values()].map((gift) => gift.occasion)]) {
    if (!names.has(fold(name))) names.set(fold(name), name);
  }
  return (name) => (name.trim() ? (names.get(fold(name)) ?? name.trim()) : FALLBACK_OCCASION);
}

/** A gift without a price still has a currency, which the app offers when someone adds the price later. */
function latestCurrency(journal: Journal): Currency {
  let latest: Gift | undefined;
  for (const gift of journal.gifts.values()) if (!latest || gift.createdAt > latest.createdAt) latest = gift;
  return latest?.currency ?? "USD";
}

function requireTwoPeople(journal: Journal, gift: Gift): void {
  requireKnown("people", journal.people, [gift.giverId, gift.recipientId]);
  if (gift.giverId === gift.recipientId) {
    throw refused(`"${gift.name}" is from and to the same person. The giver and the recipient must differ.`);
  }
}

function requireKnown(kind: "people" | "gifts", known: Map<string, unknown>, ids: string[]): void {
  const missing = [...ids].filter((id) => !known.has(id));
  if (missing.length) throw refused(`There are no ${kind} with these IDs: ${missing.slice(0, 20).join(", ")}.`);
}

const refused = (reason: string) => new ToolError(`Nothing was changed. ${reason}`);
