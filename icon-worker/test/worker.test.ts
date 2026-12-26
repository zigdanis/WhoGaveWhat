import { env, reset, runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { afterEach, describe, expect, it, vi } from "vitest";
import { IconLimiter } from "../src/limiter";
import { handle, type Env } from "../src/index";
import { ICONS, SUBGROUPS, GENERIC_KEY } from "../src/cldr-catalog";
import { emojiCriteria, groupCriteria } from "../src/catalog";
import { JEV_URL, parseAnswer, parseProbabilities, partsCount, chooseIcon } from "../src/jev";
import { PRICE_BUCKETS, explicitAmount, medianBucket, priceCriteria } from "../src/prices";

const INSTALL = "3f2b8c1e-4d5a-4e6f-8a9b-0c1d2e3f4a5b";
const NOW = Date.UTC(2026, 9, 16, 12, 0, 30);
afterEach(async () => {
  await reset();
});
const iconKey = (emoji: string) => Object.keys(ICONS).find((key) => ICONS[key].emoji === emoji)!;
const guitar = () => iconKey("🎸");
const groupFor = (key: string) => Object.keys(SUBGROUPS).find((group) => SUBGROUPS[group].keys.includes(key))!;
function request(body: unknown, init: { install?: string; ip?: string; method?: string; type?: string } = {}) {
  return new Request("https://icons.test/v1/gift-icon", {
    method: init.method ?? "POST",
    headers: {
      "Content-Type": init.type ?? "application/json",
      "X-Install-ID": init.install ?? INSTALL,
      "CF-Connecting-IP": init.ip ?? "203.0.113.7",
    },
    body: init.method === "GET" ? undefined : typeof body === "string" ? body : JSON.stringify(body),
  });
}
function reply(question: "group" | "icon", choice: string, confidence = 0.9, tokens = 1000, price?: unknown) {
  return new Response(
    JSON.stringify({
      model: "jev-1.14.0",
      answers: { [question]: { choice, confidence }, ...(price !== undefined && { price }) },
      usage: { input_tokens: tokens },
    }),
  );
}
/** A reply with several answers, e.g. `{ group: { choice, confidence, probabilities } }`. */
function replyWith(answers: Record<string, unknown>, tokens = 1000) {
  return new Response(JSON.stringify({ model: "jev-1.14.0", answers, usage: { input_tokens: tokens } }));
}
function fakeJev(...replies: Array<Response | Error>) {
  const calls: Array<{ url: string; init: RequestInit }> = [];
  const fetcher = (async (url: string, init: RequestInit) => {
    calls.push({ url, init });
    const response = replies[Math.min(calls.length - 1, replies.length - 1)];
    if (response instanceof Error) throw response;
    return response.clone();
  }) as unknown as typeof fetch;
  return { calls, fetcher };
}
const success = (confidence = 0.9) =>
  fakeJev(reply("group", groupFor(guitar())), reply("icon", guitar(), confidence, 2500));
const deps = (fetcher: typeof fetch, now = NOW) => ({ now: () => now, fetcher, sleep: async () => {} });
const testEnv = (overrides: Partial<Env> = {}): Env => ({ ...env, ...overrides });
const attemptMicros = () => Math.ceil(65_536 * 0.042);
const usd = (micros: number) => String(micros / 1_000_000);
const usage = () => env.LIMITER.get(env.LIMITER.idFromName("global")).usage(NOW);
const body = async (response: Response) => (await response.json()) as Record<string, unknown>;

describe("two-stage gift endpoint", () => {
  it("sends only the normalized name, group plus price first, selected emoji options second", async () => {
    const group = groupFor(guitar());
    const jev = fakeJev(
      reply("group", group, 0.82, 1000, { choice: "rub_5000", confidence: 0.6 }),
      reply("icon", guitar(), 0.9, 2500),
    );
    const result = await handle(request({ name: "  электро\nгитара ", currency: "RUB" }), testEnv(), deps(jev.fetcher));
    expect(await body(result)).toEqual({
      emoji: "🎸",
      confidence: 0.82,
      price: 5000,
      priceConfidence: 0.6,
      alternatives: ["🎸"],
    });
    expect(jev.calls).toHaveLength(2);
    for (const call of jev.calls) {
      expect(call.url).toBe(JEV_URL);
      expect(new Headers(call.init.headers).get("Authorization")).toBe("Bearer test-key");
      const sent = JSON.parse(call.init.body as string);
      expect(sent.state).toBe("электро гитара");
      expect(sent.model).toBe("jev-1.14.0");
      expect(JSON.stringify(sent)).not.toContain(INSTALL);
    }
    const first = JSON.parse(jev.calls[0].init.body as string);
    const second = JSON.parse(jev.calls[1].init.body as string);
    expect(Object.keys(first.questions)).toEqual(["group", "parts", "price"]);
    expect(first.questions.group.criteria).toEqual(groupCriteria());
    expect(first.questions.price.criteria).toEqual(priceCriteria("RUB"));
    expect(Object.keys(second.questions)).toEqual(["icon"]);
    expect(second.questions.icon.criteria).toEqual(emojiCriteria(group));
    expect((await usage()).dayMicros).toBe(147);
  });

  it("preserves the icon-only API and caches the combined answer", async () => {
    const jev = success(0.82);
    const fresh = await handle(request({ name: "Гитара" }), testEnv(), deps(jev.fetcher));
    expect(await fresh.text()).toBe('{"emoji":"🎸","confidence":0.82,"alternatives":["🎸"]}');
    expect(await body(await handle(request({ name: "гитара" }), testEnv(), deps(jev.fetcher)))).toEqual({
      emoji: "🎸",
      confidence: 0.82,
      alternatives: ["🎸"],
    });
    expect(jev.calls).toHaveLength(2);
  });

  it("returns null for none at either stage and applies the weaker confidence", async () => {
    const none = fakeJev(reply("group", GENERIC_KEY));
    expect(await body(await handle(request({ name: "что-то" }), testEnv(), deps(none.fetcher)))).toEqual({
      emoji: null,
      confidence: 0.9,
      alternatives: [],
    });
    expect(none.calls).toHaveLength(1);
    for (const [name, first, second] of [
      ["пусто", 0.9, GENERIC_KEY],
      ["неуверенно", 0.2, guitar()],
    ] as const) {
      const jev = fakeJev(reply("group", groupFor(guitar()), first), reply("icon", second));
      expect((await body(await handle(request({ name }), testEnv(), deps(jev.fetcher)))).emoji).toBeNull();
    }
  });

  it("keeps stage-one price when no icon fits; separates currency caches and retries missing prices after an hour", async () => {
    const jev = fakeJev(reply("group", GENERIC_KEY, 0.9, 1000, { choice: "usd_100", confidence: 0.7 }));
    expect(
      await body(await handle(request({ name: "подарок", currency: "USD" }), testEnv(), deps(jev.fetcher))),
    ).toEqual({ emoji: null, confidence: 0.9, price: 100, priceConfidence: 0.7, alternatives: [] });
    const missing = fakeJev(reply("group", GENERIC_KEY));
    await handle(request({ name: "подарок", currency: "RUB" }), testEnv(), deps(missing.fetcher));
    await handle(request({ name: "подарок", currency: "RUB" }), testEnv(), deps(missing.fetcher, NOW + 3600001));
    expect(missing.calls).toHaveLength(2);
    expect((await usage()).cachedAnswers).toBe(2);
  });

  it("preserves explicit amounts for CLDR money icons", async () => {
    const money = iconKey("💸");
    const jev = fakeJev(reply("group", groupFor(money)), reply("icon", money));
    expect(
      (await body(await handle(request({ name: "Деньги 5200р", currency: "RUB" }), testEnv(), deps(jev.fetcher))))
        .price,
    ).toBe(5200);
  });

  it("rejects malformed input and configuration before spending", async () => {
    const jev = success();
    for (const value of [
      request({ name: "a" }),
      request({ name: "x".repeat(81) }),
      request({ name: 42 }),
      request("not json"),
      request({ name: "гитара", currency: "EUR" }),
      request({ name: "гитара" }, { install: "bad" }),
      request({ name: "гитара" }, { type: "text/plain" }),
      request({ name: "гитара", pad: "x".repeat(5000) }),
    ]) {
      expect((await handle(value, testEnv(), deps(jev.fetcher))).status).toBe(400);
    }
    for (const overrides of [
      { JEV_API_KEY: undefined },
      { JEV_MAX_REQUEST_TOKENS: "" },
      { JEV_PRICE_PER_MTOK_USD: "0" },
      { MIN_CONFIDENCE: "high" },
      { MIN_PRICE_CONFIDENCE: "1.5" },
      { MONTHLY_BUDGET_USD: "" },
      { DAILY_BUDGET_USD: "-1" },
      { PER_INSTALL_PER_DAY: "1.5" },
      { GLOBAL_PER_MINUTE: undefined },
    ]) {
      expect((await handle(request({ name: "гитара" }), testEnv(overrides), deps(jev.fetcher))).status).toBe(503);
    }
    expect(jev.calls).toHaveLength(0);
  });

  it("reserves four attempts before any request and refunds unused stage two", async () => {
    const reserve = attemptMicros() * 4;
    const jev = fakeJev(reply("group", GENERIC_KEY));
    expect(
      (await handle(request({ name: "первый" }), testEnv({ DAILY_BUDGET_USD: usd(reserve - 1) }), deps(jev.fetcher)))
        .status,
    ).toBe(503);
    expect(jev.calls).toHaveLength(0);
    expect(
      (await handle(request({ name: "первый" }), testEnv({ DAILY_BUDGET_USD: usd(reserve) }), deps(jev.fetcher)))
        .status,
    ).toBe(200);
    expect((await usage()).dayMicros).toBe(42);
  });

  it("retries only the failed second stage and charges unknown usage in addition to both successful stages", async () => {
    const timeout = Object.assign(new Error("timed out"), { name: "TimeoutError" });
    const jev = fakeJev(reply("group", groupFor(guitar())), timeout, reply("icon", guitar(), 0.9, 2500));
    expect((await handle(request({ name: "гитара" }), testEnv(), deps(jev.fetcher))).status).toBe(200);
    expect(jev.calls).toHaveLength(3);
    expect(JSON.parse(jev.calls[2].init.body as string)).toEqual(JSON.parse(jev.calls[1].init.body as string));
    expect((await usage()).dayMicros).toBe(147 + attemptMicros());
  });

  it("retains known first-stage tokens when the second stage fails, without caching", async () => {
    const jev = fakeJev(reply("group", groupFor(guitar())), new Response("boom", { status: 500 }));
    const result = await handle(request({ name: "гитара" }), testEnv(), deps(jev.fetcher));
    expect(result.status).toBe(503);
    expect(result.headers.get("Retry-After")).toBe("30");
    expect((await usage()).dayMicros).toBe(42 + 2 * attemptMicros());
    expect((await usage()).cachedAnswers).toBe(0);
  });

  it("does not charge rejected requests, and counts valid usage on malformed choices", async () => {
    const rejected = fakeJev(new Response("bad key", { status: 401 }));
    const result = await handle(request({ name: "гитара" }), testEnv(), deps(rejected.fetcher));
    expect(result.headers.get("Retry-After")).toBe("300");
    expect(rejected.calls).toHaveLength(1);
    expect((await usage()).dayMicros).toBe(0);
    const malformed = fakeJev(reply("group", "__proto__", 0.9, 1000));
    expect((await handle(request({ name: "гитара" }), testEnv(), deps(malformed.fetcher))).status).toBe(503);
    expect((await usage()).dayMicros).toBe(42);
  });
});

describe("ranked alternatives", () => {
  const key = (emoji: string) => iconKey(emoji);
  const instrumentGroup = groupFor(key("🎸"));
  const musicGroup = groupFor(key("🎤"));
  const firstStage = (probabilities: unknown, choice = instrumentGroup, confidence = 0.7) =>
    replyWith({ group: { choice, confidence, probabilities } });

  it("asks the runner-up subgroup in the same second request and ranks by p(subgroup) × p(emoji)", async () => {
    expect([instrumentGroup, musicGroup]).toEqual(["musical_instrument", "music"]);
    const jev = fakeJev(
      firstStage({ [instrumentGroup]: 0.7, [musicGroup]: 0.2, [GENERIC_KEY]: 0.1 }),
      replyWith(
        {
          icon: {
            choice: key("🎸"),
            confidence: 0.6,
            probabilities: { [key("🎸")]: 0.6, [key("🎻")]: 0.3, [key("🎹")]: 0.1 },
          },
          icon2: {
            choice: key("🎤"),
            confidence: 0.5,
            probabilities: { [key("🎤")]: 0.5, [key("🎧")]: 0.4, [GENERIC_KEY]: 0.1 },
          },
        },
        2500,
      ),
    );
    const fresh = await handle(request({ name: "гитара" }), testEnv(), deps(jev.fetcher));
    const text = await fresh.text();
    // 🎸 .42, 🎻 .21, 🎤 .10, 🎧 .08, 🎹 .07; none is never an alternative.
    expect(JSON.parse(text)).toEqual({ emoji: "🎸", confidence: 0.6, alternatives: ["🎸", "🎻", "🎤", "🎧", "🎹"] });
    expect(jev.calls).toHaveLength(2);
    const second = JSON.parse(jev.calls[1].init.body as string);
    expect(Object.keys(second.questions)).toEqual(["icon", "icon2"]);
    expect(second.questions.icon.criteria).toEqual(emojiCriteria(instrumentGroup));
    expect(second.questions.icon2.criteria).toEqual(emojiCriteria(musicGroup));
    expect(second.questions.icon2.instructions).toBe(second.questions.icon.instructions);
    // The cached answer is the same response, byte for byte.
    expect(await (await handle(request({ name: "Гитара" }), testEnv(), deps(jev.fetcher))).text()).toBe(text);
    expect(jev.calls).toHaveLength(2);
  });

  it("asks only the selected subgroup when no other has 5% or more, never none", async () => {
    const jev = fakeJev(
      firstStage({ [instrumentGroup]: 0.86, [musicGroup]: 0.04, [GENERIC_KEY]: 0.1 }),
      replyWith({ icon: { choice: key("🎸"), confidence: 0.9, probabilities: { [key("🎸")]: 0.9, [key("🎻")]: 0.1 } } }),
    );
    expect(await body(await handle(request({ name: "гитара" }), testEnv(), deps(jev.fetcher)))).toEqual({
      emoji: "🎸",
      confidence: 0.7,
      alternatives: ["🎸", "🎻"],
    });
    expect(Object.keys(JSON.parse(jev.calls[1].init.body as string).questions)).toEqual(["icon"]);
  });

  it("keeps score order, caps the list at five, drops candidates under 2% and keeps a dropped shown emoji last", async () => {
    const instruments = ["🎷", "🪗", "🎸", "🎹", "🎺", "🎻", "🪕"].map(key);
    const probabilities = Object.fromEntries(instruments.map((k, i) => [k, [0.3, 0.2, 0.15, 0.12, 0.1, 0.1, 0.03][i]]));
    const jev = fakeJev(
      firstStage({ [instrumentGroup]: 0.5, [musicGroup]: 0.5 }),
      replyWith({
        icon: { choice: key("🎻"), confidence: 0.8, probabilities },
        icon2: { choice: key("🎤"), confidence: 0.9, probabilities: { [key("🎤")]: 0.03 } },
      }),
    );
    // 🎷 .15, 🪗 .10, 🎸 .075, 🎹 .06, 🎺 .05, 🎻 .05: the shown 🎻 ranks sixth and replaces 🎺.
    expect(await body(await handle(request({ name: "скрипка" }), testEnv(), deps(jev.fetcher)))).toEqual({
      emoji: "🎻",
      confidence: 0.7,
      alternatives: ["🎷", "🪗", "🎸", "🎹", "🎻"],
    });
  });

  it("never gives the wrapped gift a slot, even as the shown emoji, which stays for older apps", async () => {
    const event = groupFor("e_1f381");
    const keys = ["e_1f381", "e_1f388", "e_1f389", "e_1f38a", "e_1f380", "e_1f384"];
    const probabilities = Object.fromEntries(keys.map((k, i) => [k, [0.4, 0.2, 0.15, 0.1, 0.08, 0.07][i]]));
    const jev = fakeJev(
      firstStage({ [event]: 0.9, [GENERIC_KEY]: 0.1 }, event, 0.9),
      replyWith({ icon: { choice: "e_1f381", confidence: 0.4, probabilities } }),
    );
    // 🎁 scores highest; left out before the cut to five, it lets the sixth candidate 🎄 in.
    expect(await body(await handle(request({ name: "подарок на праздник" }), testEnv(), deps(jev.fetcher)))).toEqual({
      emoji: "🎁",
      confidence: 0.4,
      alternatives: ["🎈", "🎉", "🎊", "🎀", "🎄"],
    });
  });

  it("does not move the shown emoji ahead of a runner-up candidate with a higher score", async () => {
    const jev = fakeJev(
      firstStage({ [instrumentGroup]: 0.5, [musicGroup]: 0.5 }),
      replyWith({
        icon: { choice: key("🎸"), confidence: 0.5, probabilities: { [key("🎸")]: 0.5, [key("🎻")]: 0.5 } },
        icon2: { choice: key("🎤"), confidence: 0.9, probabilities: { [key("🎤")]: 0.9, [key("🎧")]: 0.1 } },
      }),
    );
    expect(await body(await handle(request({ name: "гитара" }), testEnv(), deps(jev.fetcher)))).toEqual({
      emoji: "🎸",
      confidence: 0.5,
      alternatives: ["🎤", "🎸", "🎻", "🎧"],
    });
  });

  it("lists candidates without a shown emoji when confidence is low or stage two says none", async () => {
    const low = fakeJev(
      firstStage({ [instrumentGroup]: 0.9 }, instrumentGroup, 0.2),
      replyWith({ icon: { choice: key("🎸"), confidence: 0.9, probabilities: { [key("🎸")]: 0.7, [key("🎻")]: 0.3 } } }),
    );
    expect(await body(await handle(request({ name: "гитара" }), testEnv(), deps(low.fetcher)))).toEqual({
      emoji: null,
      confidence: 0.2,
      alternatives: ["🎸", "🎻"],
    });
    const none = fakeJev(
      firstStage({ [instrumentGroup]: 0.9 }),
      replyWith({
        icon: { choice: GENERIC_KEY, confidence: 0.6, probabilities: { [GENERIC_KEY]: 0.6, [key("🎹")]: 0.4 } },
      }),
    );
    expect(await body(await handle(request({ name: "что-то музыкальное" }), testEnv(), deps(none.fetcher)))).toEqual({
      emoji: null,
      confidence: 0.6,
      alternatives: ["🎹"],
    });
  });

  it("falls back to the primary choice when probabilities are missing or malformed, and ignores a bad icon2", async () => {
    for (const probabilities of [undefined, "0.7", [0.7], { [instrumentGroup]: "0.7" }, { [instrumentGroup]: 2 }]) {
      const jev = fakeJev(firstStage(probabilities), reply("icon", key("🎸"), 0.9, 2500));
      const result = await body(await handle(request({ name: `гитара ${String(probabilities)}` }), testEnv(), deps(jev.fetcher)));
      expect(result).toEqual({ emoji: "🎸", confidence: 0.7, alternatives: ["🎸"] });
      expect(Object.keys(JSON.parse(jev.calls[1].init.body as string).questions)).toEqual(["icon"]);
      await reset();
    }
    const jev = fakeJev(
      firstStage({ [instrumentGroup]: 0.6, [musicGroup]: 0.4 }),
      replyWith({
        icon: { choice: key("🎸"), confidence: 0.9, probabilities: { [key("🎸")]: "high" } },
        icon2: { choice: key("🎸"), confidence: 0.9 },
      }),
    );
    expect(await body(await handle(request({ name: "гитара" }), testEnv(), deps(jev.fetcher)))).toEqual({
      emoji: "🎸",
      confidence: 0.7,
      alternatives: ["🎸"],
    });
  });

  it("validates a distribution against the options asked", () => {
    const options = { a: "", b: "", none: "" };
    expect(parseProbabilities({ a: 0.6, b: 0.3, none: 0.1 }, options)).toEqual({ a: 0.6, b: 0.3, none: 0.1 });
    expect(parseProbabilities({ a: 0.6, other: 0.4, toString: 1 }, options)).toEqual({ a: 0.6 });
    expect(parseProbabilities({ a: 0.52, b: 0.53 }, options)).toEqual({ a: 0.52, b: 0.53 });
    for (const bad of [undefined, null, "a", [0.5], {}, { other: 1 }, { a: -0.1 }, { a: "0.5" }, { a: 0.9, b: 0.9 }, { a: 0, b: 0 }]) {
      expect(parseProbabilities(bad, options)).toBeNull();
    }
    expect(parseProbabilities(Object.create({ a: 1 }), options)).toBeNull();
  });
});

describe("composite icons", () => {
  const key = (emoji: string) => iconKey(emoji);
  const parts = (probabilities: Record<string, number>) => ({
    choice: Object.entries(probabilities).sort((a, b) => b[1] - a[1])[0][0],
    confidence: 0.9,
    probabilities,
  });
  const stageOne = (groups: Record<string, number>, partsAnswer: unknown) =>
    replyWith({
      group: { choice: Object.keys(groups)[0], confidence: Object.values(groups)[0], probabilities: groups },
      parts: partsAnswer,
    });
  const choice = (probabilities: Record<string, number>) => ({
    choice: Object.keys(probabilities)[0],
    confidence: Object.values(probabilities)[0],
    probabilities,
  });

  it("asks the next subgroups for a two-part gift and shows the other part first, the item last", async () => {
    const jev = fakeJev(
      stageOne({ clothing: 0.92, person_sport: 0.05, sport: 0.03 }, parts({ "1": 0.03, "2": 0.97 })),
      replyWith({
        icon: choice({ [key("🧥")]: 0.99, [key("🥽")]: 0.01 }),
        icon2: choice({ [GENERIC_KEY]: 0.15, [key("🏂")]: 0.81 }),
        icon3: choice({ [key("🎿")]: 0.38, [GENERIC_KEY]: 0.3 }),
      }),
    );
    const fresh = await handle(request({ name: "сноубордическая куртка" }), testEnv(), deps(jev.fetcher));
    const text = await fresh.text();
    expect(JSON.parse(text)).toEqual({ emoji: "🧥", confidence: 0.92, alternatives: ["🧥", "🏂"], composite: "🏂🧥" });
    const second = JSON.parse(jev.calls[1].init.body as string);
    expect(Object.keys(second.questions)).toEqual(["icon", "icon2", "icon3"]);
    expect(second.questions.icon3.criteria).toEqual(emojiCriteria("sport"));
    // The cached answer keeps the composite, byte for byte.
    expect(await (await handle(request({ name: "Сноубордическая куртка" }), testEnv(), deps(jev.fetcher))).text()).toBe(text);
    expect(jev.calls).toHaveLength(2);
  });

  it("prefers a part from another Unicode group, then fills a three-part set from the primary subgroup", async () => {
    const mug = fakeJev(
      stageOne({ dishware: 0.46, drink: 0.36, cat_face: 0.16 }, parts({ "1": 0, "2": 1 })),
      replyWith({
        icon: choice({ [key("🏺")]: 0.49, [GENERIC_KEY]: 0.35 }),
        icon2: choice({ [key("🍺")]: 0.58, [key("🍵")]: 0.19 }),
        icon3: choice({ [GENERIC_KEY]: 0.74, [key("😺")]: 0.2 }),
      }),
    );
    expect(await body(await handle(request({ name: "кружка с котиком" }), testEnv(), deps(mug.fetcher)))).toMatchObject({
      emoji: "🏺",
      composite: "😺🏺",
    });
    const set = fakeJev(
      stageOne({ drink: 0.91, food_sweet: 0.08, event: 0.01 }, parts({ "1": 0.01, "2": 0.01, "3": 0.98 })),
      replyWith({
        icon: choice({ [key("☕")]: 0.6, [key("🍵")]: 0.3, [key("🫖")]: 0.1 }),
        icon2: choice({ [key("🍫")]: 0.73, [GENERIC_KEY]: 0.18 }),
        icon3: choice({ [GENERIC_KEY]: 0.51 }),
      }),
    );
    expect(await body(await handle(request({ name: "чай кофе шоколад" }), testEnv(), deps(set.fetcher)))).toMatchObject({
      emoji: "☕",
      composite: "🍫🍵☕",
    });
    expect(Object.keys(JSON.parse(set.calls[1].init.body as string).questions)).toEqual(["icon", "icon2", "icon3"]);
  });

  it("sends no composite for one part, a part under 15%, a low-confidence icon, or a missing parts answer", async () => {
    const single = fakeJev(
      stageOne({ clothing: 0.92, person_sport: 0.08 }, parts({ "1": 0.6, "2": 0.4 })),
      replyWith({ icon: choice({ [key("🧥")]: 0.99 }), icon2: choice({ [key("🏂")]: 0.81 }) }),
    );
    expect(await body(await handle(request({ name: "куртка" }), testEnv(), deps(single.fetcher)))).not.toHaveProperty(
      "composite",
    );
    const weak = fakeJev(
      stageOne({ clothing: 0.92, person_sport: 0.08 }, parts({ "2": 1 })),
      replyWith({ icon: choice({ [key("🧥")]: 0.99 }), icon2: choice({ [GENERIC_KEY]: 0.9, [key("🏂")]: 0.1 }) }),
    );
    expect(await body(await handle(request({ name: "куртка лыжная" }), testEnv(), deps(weak.fetcher)))).not.toHaveProperty(
      "composite",
    );
    const unsure = fakeJev(
      stageOne({ clothing: 0.92, person_sport: 0.08 }, parts({ "2": 1 })),
      replyWith({ icon: choice({ [key("🧥")]: 0.2, [key("🥽")]: 0.2 }), icon2: choice({ [key("🏂")]: 0.9 }) }),
    );
    const low = await body(await handle(request({ name: "куртка с чем-то" }), testEnv(), deps(unsure.fetcher)));
    expect(low).toMatchObject({ emoji: null });
    expect(low).not.toHaveProperty("composite");
    const missing = fakeJev(
      stageOne({ clothing: 0.92, person_sport: 0.08 }, { choice: "7", confidence: 0.9 }),
      replyWith({ icon: choice({ [key("🧥")]: 0.99 }), icon2: choice({ [key("🏂")]: 0.81 }) }),
    );
    expect(await body(await handle(request({ name: "куртка зимняя" }), testEnv(), deps(missing.fetcher)))).not.toHaveProperty(
      "composite",
    );
    expect(Object.keys(JSON.parse(missing.calls[1].init.body as string).questions)).toEqual(["icon", "icon2"]);
  });

  it("never pairs two guesses for the same item when the other part is missing", async () => {
    const jev = fakeJev(
      stageOne({ clothing: 0.92, person_sport: 0.05, sport: 0.03 }, parts({ "2": 1 })),
      replyWith({ icon: choice({ [key("🧥")]: 0.62, [key("🥼")]: 0.38 }) }),
    );
    const answer = await body(await handle(request({ name: "сноубордическая куртка" }), testEnv(), deps(jev.fetcher)));
    expect(answer).toEqual({ emoji: "🧥", confidence: 0.62, alternatives: ["🧥", "🥼"] });
  });

  it("asks both flag halves for a flag part and takes the more confident one", async () => {
    const jev = fakeJev(
      stageOne({ transport_air: 0.6, country_flag_m_z: 0.3, country_flag_a_l: 0.1 }, parts({ "2": 1 })),
      replyWith({
        icon: choice({ [key("✈️")]: 0.9 }),
        icon2: choice({ [key("🇦🇪")]: 0.2, [GENERIC_KEY]: 0.8 }),
        icon3: choice({ [key("🇯🇵")]: 0.99 }),
      }),
    );
    expect(await body(await handle(request({ name: "полёт в Японию" }), testEnv(), deps(jev.fetcher)))).toMatchObject({
      emoji: "✈️",
      composite: "🇯🇵✈️",
    });
    const second = JSON.parse(jev.calls[1].init.body as string);
    expect(Object.values(second.questions).map((q) => (q as { criteria: unknown }).criteria)).toEqual(
      ["transport_air", "country_flag_m_z", "country_flag_a_l"].map(emojiCriteria),
    );
  });

  it("asks a flag part with both halves or not at all when the four-question budget is short", async () => {
    const jev = fakeJev(
      stageOne({ drink: 0.5, food_sweet: 0.3, event: 0.1, country_flag_m_z: 0.1 }, parts({ "3": 1 })),
      replyWith({ icon: choice({ [key("☕")]: 0.9 }) }),
    );
    await handle(request({ name: "чай кофе шоколад" }), testEnv(), deps(jev.fetcher));
    const asked = Object.values(JSON.parse(jev.calls[1].init.body as string).questions).map(
      (q) => (q as { criteria: unknown }).criteria,
    );
    expect(asked).toEqual(["drink", "food_sweet", "event"].map(emojiCriteria));
  });

  it("fills a set of three from the item's own subgroup only after another subgroup gave a part", async () => {
    const jev = fakeJev(
      stageOne({ clothing: 0.92, person_sport: 0.08 }, parts({ "3": 1 })),
      replyWith({ icon: choice({ [key("🧥")]: 0.62, [key("🥼")]: 0.38 }), icon2: choice({ [GENERIC_KEY]: 1 }) }),
    );
    expect(await body(await handle(request({ name: "куртки" }), testEnv(), deps(jev.fetcher)))).not.toHaveProperty(
      "composite",
    );
  });

  it("reads the parts answer from its distribution, falling back to the choice", () => {
    const answer = (key: string, probabilities: Record<string, number> | null) => ({ key, confidence: 0.9, probabilities });
    expect(partsCount(null)).toBe(1);
    expect(partsCount(answer("2", null))).toBe(2);
    expect(partsCount(answer("2", { "1": 0.5, "2": 0.5 }))).toBe(1);
    expect(partsCount(answer("1", { "1": 0.32, "2": 0.68 }))).toBe(2);
    expect(partsCount(answer("2", { "1": 0.2, "2": 0.35, "3": 0.45 }))).toBe(3);
    // A distribution that lists only one emoji still means one.
    expect(partsCount(answer("1", { "1": 0.45 }))).toBe(1);
  });
});

describe("split flag subgroups", () => {
  const key = (emoji: string) => iconKey(emoji);

  it("asks both halves and takes the other half's flag when the selected half has none", async () => {
    const jev = fakeJev(
      replyWith({
        group: {
          choice: "country_flag_m_z",
          confidence: 0.51,
          probabilities: { country_flag_m_z: 0.51, country_flag_a_l: 0.3, place_map: 0.16 },
        },
      }),
      replyWith({
        icon: { choice: GENERIC_KEY, confidence: 0.55, probabilities: { [GENERIC_KEY]: 0.55, [key("🇦🇪")]: 0.03 } },
        icon2: { choice: key("🇯🇵"), confidence: 0.9, probabilities: { [key("🇯🇵")]: 0.9, [key("🇨🇳")]: 0.02 } },
      }),
    );
    // 🇯🇵 gets both halves' .81; the M–Z half keeps its own .51, so 🇦🇪 (.015) stays under the floor.
    expect(await body(await handle(request({ name: "поездка в Японию" }), testEnv(), deps(jev.fetcher)))).toEqual({
      emoji: "🇯🇵",
      confidence: 0.81,
      alternatives: ["🇯🇵"],
    });
    // The other half comes before the runner-up, whose missing answer only drops it.
    const second = JSON.parse(jev.calls[1].init.body as string);
    expect(Object.keys(second.questions)).toEqual(["icon", "icon2", "icon3"]);
    expect(second.questions.icon2.criteria).toEqual(emojiCriteria("country_flag_a_l"));
    expect(second.questions.icon3.criteria).toEqual(emojiCriteria("place_map"));
  });

  it("keeps a valid other half when the selected half's answer is unusable", async () => {
    const jev = fakeJev(
      replyWith({ group: { choice: "country_flag_m_z", confidence: 0.9, probabilities: { country_flag_m_z: 0.9 } } }),
      replyWith({
        icon: { choice: "toString", confidence: 0.9 },
        icon2: { choice: key("🇯🇵"), confidence: 0.99, probabilities: { [key("🇯🇵")]: 0.99 } },
      }),
    );
    expect(await body(await handle(request({ name: "поездка в Японию" }), testEnv(), deps(jev.fetcher)))).toEqual({
      emoji: "🇯🇵",
      confidence: 0.9,
      alternatives: ["🇯🇵"],
    });
  });

  it("fails rather than cache no icon when the selected half is unusable and the other says none", async () => {
    const jev = fakeJev(
      replyWith({ group: { choice: "country_flag_m_z", confidence: 0.9, probabilities: { country_flag_m_z: 0.9 } } }),
      replyWith({ icon: { choice: "toString", confidence: 0.9 }, icon2: { choice: GENERIC_KEY, confidence: 0.9 } }),
    );
    expect((await handle(request({ name: "поездка куда-то" }), testEnv(), deps(jev.fetcher))).status).toBe(503);
    expect(jev.calls).toHaveLength(2);
  });

  it("leaves the losing half's flags out of the alternatives even when stage one favoured it", async () => {
    const jev = fakeJev(
      replyWith({
        group: {
          choice: "country_flag_m_z",
          confidence: 0.9,
          probabilities: { country_flag_m_z: 0.9, country_flag_a_l: 0.05, place_map: 0.05 },
        },
      }),
      replyWith({
        icon: { choice: GENERIC_KEY, confidence: 0.9, probabilities: { [GENERIC_KEY]: 0.9, [key("🇦🇪")]: 0.05 } },
        icon2: { choice: key("🇯🇵"), confidence: 0.95, probabilities: { [key("🇯🇵")]: 0.95 } },
      }),
    );
    const answer = await body(await handle(request({ name: "поездка в Японию" }), testEnv(), deps(jev.fetcher)));
    expect(answer).toMatchObject({ emoji: "🇯🇵", alternatives: ["🇯🇵"] });
  });

  it("keeps the selected half's flag when it is the more confident one", async () => {
    const jev = fakeJev(
      replyWith({ group: { choice: "country_flag_m_z", confidence: 0.9, probabilities: { country_flag_m_z: 0.9 } } }),
      replyWith({
        icon: { choice: key("🇹🇷"), confidence: 0.95, probabilities: { [key("🇹🇷")]: 0.95 } },
        icon2: { choice: key("🇨🇾"), confidence: 0.2, probabilities: { [key("🇨🇾")]: 0.2, [key("🇨🇿")]: 0.2 } },
      }),
    );
    expect(await body(await handle(request({ name: "поездка в Турцию" }), testEnv(), deps(jev.fetcher)))).toEqual({
      emoji: "🇹🇷",
      confidence: 0.9,
      alternatives: ["🇹🇷"],
    });
  });
});

describe("stage reply validation", () => {
  const json = (question: string, choice: unknown, confidence: unknown = 0.9) => ({
    answers: { [question]: { choice, confidence } },
    usage: { input_tokens: 1000 },
  });
  it("validates each stage against only the options actually asked", () => {
    const group = groupFor(guitar());
    expect(parseAnswer(json("group", group)).key).toBe(group);
    expect(parseAnswer(json("icon", guitar()), [group]).key).toBe(guitar());
    expect(() => parseAnswer(json("icon", iconKey("🌹")), [group])).toThrow("unknown choice");
    expect(() => parseAnswer(json("group", "toString"))).toThrow();
    expect(() => parseAnswer(json("group", group, NaN))).toThrow();
    expect(() => parseAnswer({})).toThrow();
  });
});

describe("explicit amounts", () => {
  it.each([
    ["Деньги 5000р", 5_000],
    ["5 000 ₽", 5_000],
    ["5\u00a0000₽", 5_000],
    ["сертификат на 3000", 3_000],
    ["$100", 100],
    ["5к", 5_000],
    ["5К на подарок", 5_000],
    ["5k", 5_000],
    ["10 тыс", 10_000],
    ["10 тыс.", 10_000],
    ["10 тысяч рублей", 10_000],
    ["1.5к", 1_500],
    ["1,000", 1_000],
    ["1 000 000", 1_000_000],
    ["10 000 000", 10_000_000],
    // "к" before more letters is a unit, not the thousands multiplier.
    ["5 кг", 5],
    // A year-like number counts only with a currency mark; round amounts are never years.
    ["Деньги 1897р", 1_897],
    ["$2026", 2_026],
    ["1950 рублей", 1_950],
    ["Деньги 2000", 2_000],
    ["сертификат на 1500", 1_500],
    ["Деньги 1 950", 1_950],
    ["1950 rubles", 1_950],
    ["1950 euros", 1_950],
  ])("reads %j as %i", (name, amount) => {
    expect(explicitAmount(name)).toBe(amount);
  });

  it.each([
    ["Деньги", "no number"],
    ["500 или 1000", "several numbers"],
    ["5000 + 3000", "several numbers"],
    ["12 345 678", "above 10 000 000"],
    ["20000000 ₽", "above 10 000 000"],
    ["0", "zero"],
    ["0к", "zero"],
    ["2.5", "not a whole amount"],
    ["золотая монета 1897", "a year"],
    ["конверт 2026", "a year"],
    ["купюра 1961 года", "a year"],
  ])("ignores %j (%s)", (name) => {
    expect(explicitAmount(name)).toBeNull();
  });
});

describe("limiter", () => {
  const limits = {
    monthlyBudgetMicros: 1_000_000,
    dailyBudgetMicros: 1_000_000,
    perInstallPerDay: 100,
    perIpPerMinute: 1,
    globalPerMinute: 100,
  };
  const client = { installID: INSTALL, ip: "203.0.113.7" };

  function limiter() {
    return env.LIMITER.get(env.LIMITER.idFromName("global"));
  }

  function rows(stub: ReturnType<typeof limiter>) {
    return runInDurableObject(stub, async (_instance, state) => ({
      counters: state.storage.sql
        .exec<{ scope: string; bucket: string }>("SELECT scope, bucket FROM counters")
        .toArray(),
      cache: state.storage.sql.exec("SELECT hash FROM cache").toArray().length,
      reservations: state.storage.sql.exec("SELECT id FROM reservations").toArray().length,
      keys: state.storage.sql.exec("SELECT day FROM hash_keys").toArray().length,
      alarm: await state.storage.getAlarm(),
    }));
  }

  it("adds the price and alternatives columns to a cache table created before them", async () => {
    const stub = limiter();
    // The production table, as it was before prices.
    const columns = await runInDurableObject(stub, async (_instance, state) => {
      const sql = state.storage.sql;
      sql.exec("DROP TABLE cache");
      sql.exec(
        "CREATE TABLE cache (hash TEXT PRIMARY KEY, icon TEXT, confidence REAL NOT NULL, created INTEGER NOT NULL)",
      );
      sql.exec("INSERT INTO cache (hash, icon, confidence, created) VALUES ('old', 'rose', 0.8, ?)", NOW);
      return sql
        .exec<{ name: string }>("PRAGMA table_info(cache)")
        .toArray()
        .map((column) => column.name);
    });
    expect(columns).toEqual(["hash", "icon", "confidence", "created"]);

    // A fresh instance over the same storage runs the constructor again; twice must be harmless.
    const migrated = await runInDurableObject(stub, async (_instance, state) => {
      const instance = new IconLimiter(state, env);
      new IconLimiter(state, env);
      const names = state.storage.sql
        .exec<{ name: string }>("PRAGMA table_info(cache)")
        .toArray()
        .map((column) => column.name);
      return {
        names,
        cached: await instance.admit({ cacheKey: "old", ...client, now: NOW, limits, reservationMicros: 10 }),
      };
    });
    expect(migrated.names).toEqual([
      "hash",
      "icon",
      "confidence",
      "created",
      "price",
      "price_confidence",
      "alternatives",
      "composite",
    ]);
    expect(migrated.cached).toEqual({
      kind: "cached",
      key: "rose",
      confidence: 0.8,
      alternatives: [],
      composite: [],
      price: null,
      priceConfidence: null,
    });
  });

  it("returns the cached alternatives, composite, price and its confidence", async () => {
    const stub = limiter();
    const admitted = await stub.admit({ cacheKey: "k1", ...client, now: NOW, limits, reservationMicros: 10 });
    if (admitted.kind !== "go") throw new Error("not admitted");
    await stub.settle({
      reservationId: admitted.reservationId,
      costMicros: 5,
      answer: {
        cacheKey: "k1",
        key: "guitar",
        confidence: 0.9,
        alternatives: ["guitar", "violin"],
        composite: ["microphone", "guitar"],
        price: 5_000,
        priceConfidence: 0.4,
      },
      now: NOW,
    });
    const again = await stub.admit({ cacheKey: "k1", ...client, now: NOW, limits, reservationMicros: 10 });
    expect(again).toEqual({
      kind: "cached",
      key: "guitar",
      confidence: 0.9,
      alternatives: ["guitar", "violin"],
      composite: ["microphone", "guitar"],
      price: 5_000,
      priceConfidence: 0.4,
    });
  });

  it("reads unreadable stored alternatives as none", async () => {
    const stub = limiter();
    await runInDurableObject(stub, async (_instance, state) => {
      const insert = "INSERT INTO cache (hash, icon, confidence, created, alternatives) VALUES (?, 'rose', 0.8, ?, ?)";
      state.storage.sql.exec(insert, "broken", NOW, "not json");
      state.storage.sql.exec(insert, "mixed", NOW, '["rose", 7, null]');
    });
    expect(await stub.admit({ cacheKey: "broken", ...client, now: NOW, limits, reservationMicros: 10 })).toMatchObject({
      kind: "cached",
      alternatives: [],
    });
    expect(await stub.admit({ cacheKey: "mixed", ...client, now: NOW, limits, reservationMicros: 10 })).toMatchObject({
      kind: "cached",
      alternatives: ["rose"],
    });
  });

  it("keeps newer rate counters when an older request settles late", async () => {
    const stub = limiter();
    const older = await stub.admit({ cacheKey: "k1", ...client, now: NOW, limits, reservationMicros: 10 });
    const later = NOW + 60_000;
    const newer = await stub.admit({ cacheKey: "k2", ...client, now: later, limits, reservationMicros: 10 });
    expect(older.kind).toBe("go");
    expect(newer.kind).toBe("go");
    if (older.kind !== "go") return;
    await stub.settle({ reservationId: older.reservationId, costMicros: 5, now: NOW });
    const third = await stub.admit({ cacheKey: "k3", ...client, now: later, limits, reservationMicros: 10 });
    expect(third.kind).toBe("rate_limited");
  });

  it("stores no raw identifiers and counts them under a different key each day", async () => {
    const stub = limiter();
    await stub.admit({ cacheKey: "k1", ...client, now: NOW, limits, reservationMicros: 10 });
    await stub.admit({ cacheKey: "k2", ...client, now: NOW + 86_400_000, limits, reservationMicros: 10 });
    const { counters, keys } = await rows(stub);
    const installs = counters.filter((row) => row.scope.startsWith("install:")).map((row) => row.scope);
    expect(installs).toHaveLength(2);
    expect(installs[0]).not.toBe(installs[1]);
    expect(JSON.stringify(counters)).not.toContain(INSTALL);
    expect(JSON.stringify(counters)).not.toContain("203.0.113.7");
    expect(keys).toBe(2);
  });

  it("keeps check-and-increment atomic for concurrent requests", async () => {
    const stub = limiter();
    const results = await Promise.all(
      Array.from({ length: 10 }, (_, i) =>
        stub.admit({
          cacheKey: `k${i}`,
          ...client,
          now: NOW,
          limits: { ...limits, perIpPerMinute: 3 },
          reservationMicros: 10,
        }),
      ),
    );
    expect(results.filter((result) => result.kind === "go")).toHaveLength(3);
  });

  it("keeps only today's and yesterday's hash keys and day counters", async () => {
    const stub = limiter();
    const day = 86_400_000;
    await stub.admit({ cacheKey: "k1", ...client, now: NOW, limits, reservationMicros: 10 });
    await stub.admit({ cacheKey: "k2", ...client, now: NOW + day, limits, reservationMicros: 10 });
    expect((await rows(stub)).keys).toBe(2);
    await stub.admit({ cacheKey: "k3", ...client, now: NOW + 2 * day, limits, reservationMicros: 10 });
    const { counters, keys } = await rows(stub);
    expect(keys).toBe(2);
    const days = counters.filter((row) => row.scope.startsWith("install:")).map((row) => row.bucket);
    expect(days.sort()).toEqual(["2026-10-17", "2026-10-18"]);
  });

  it("prunes expired data on an alarm without further traffic", async () => {
    const stub = limiter();
    // The alarm uses the real clock, so the data is created relative to it.
    const old = Date.now() - 3 * 86_400_000;
    const admitted = await stub.admit({ cacheKey: "k1", ...client, now: old, limits, reservationMicros: 10 });
    if (admitted.kind !== "go") throw new Error("not admitted");
    await stub.settle({
      reservationId: admitted.reservationId,
      costMicros: 5,
      answer: {
        cacheKey: "k1",
        key: "rose",
        confidence: 0.9,
        alternatives: [],
        composite: [],
        price: null,
        priceConfidence: null,
      },
      now: Date.now() - 31 * 86_400_000,
    });
    await stub.admit({
      cacheKey: "k2",
      ...client,
      now: old,
      limits: { ...limits, perIpPerMinute: 2 },
      reservationMicros: 10,
    });
    const before = await rows(stub);
    expect(before.alarm).not.toBeNull();
    expect(before.keys).toBe(1);

    expect(await runDurableObjectAlarm(stub)).toBe(true);
    const after = await rows(stub);
    expect(after.counters.filter((row) => row.scope !== "spend")).toEqual([]);
    expect([after.cache, after.reservations, after.keys]).toEqual([0, 0, 0]);
    // Nothing left that expires, so the alarm stops.
    expect(after.alarm).toBeNull();
  });

  it("keeps waking while data remains", async () => {
    const stub = limiter();
    await stub.admit({ cacheKey: "k1", ...client, now: Date.now(), limits, reservationMicros: 10 });
    expect(await runDurableObjectAlarm(stub)).toBe(true);
    const after = await rows(stub);
    expect(after.keys).toBe(1);
    expect(after.alarm).not.toBeNull();
  });
});

describe("price distribution", () => {
  it("takes the first bucket where half of the probability is reached", () => {
    expect(medianBucket("USD", { usd_5: 0.6, usd_10: 0.4 })).toEqual({ bucket: 5, confidence: 1 });
    expect(medianBucket("USD", { usd_100: 0.3, usd_150: 0.3, usd_200: 0.4 })).toEqual({ bucket: 150, confidence: 1 });
    // Two far-apart peaks: the median sits between them with little probability nearby.
    expect(medianBucket("RUB", { rub_300: 0.45, rub_1000: 0.1, rub_1000000: 0.45 })).toEqual({
      bucket: 1_000,
      confidence: 0,
    });
    // The top bucket has a neighbour on one side only.
    expect(medianBucket("USD", { usd_20000: 1 })).toEqual({ bucket: 20_000, confidence: 1 });
  });

  it("accepts a sum that rounding moved slightly off 1", () => {
    expect(medianBucket("USD", { usd_5: 0.52, usd_10: 0.53 })).toEqual({ bucket: 10, confidence: 1 });
  });

  it.each([
    undefined,
    null,
    "usd_5",
    {},
    { usd_5: -0.1, usd_10: 1 },
    { usd_5: "0.5", usd_10: 0.5 },
    { usd_5: 0.2 },
    { usd_5: 0.9, usd_10: 0.9 },
    { usd_5: 0.5, rub_300: 0.5 },
  ])("has no estimate for %j", (probabilities) => {
    expect(medianBucket("USD", probabilities)).toBeNull();
  });

  it("ignores options of the other currency and inherited keys", () => {
    expect(medianBucket("USD", { rub_300: 1 })).toBeNull();
    expect(medianBucket("USD", Object.create({ usd_5: 1 }))).toBeNull();
  });
});

describe("endpoint guards and accounting", () => {
  it("keeps routing, grapheme length and streamed body limits", async () => {
    const jev = success();
    expect((await handle(new Request("https://icons.test/health"), testEnv(), deps(jev.fetcher))).status).toBe(200);
    expect((await handle(new Request("https://icons.test/wrong"), testEnv(), deps(jev.fetcher))).status).toBe(404);
    expect((await handle(request({}, { method: "GET" }), testEnv(), deps(jev.fetcher))).status).toBe(405);
    expect((await handle(request({ name: "👨‍👩‍👧".repeat(80) }), testEnv(), deps(jev.fetcher))).status).toBe(200);
    let pulled = 0;
    const streamed = new Request("https://icons.test/v1/gift-icon", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Install-ID": INSTALL },
      body: new ReadableStream<Uint8Array>({
        pull(controller) {
          pulled++;
          controller.enqueue(new Uint8Array(1024));
        },
      }),
    });
    expect((await handle(streamed, testEnv(), deps(jev.fetcher))).status).toBe(400);
    expect(pulled).toBeLessThan(10);
  });

  it("retains per-install, per-IP and global rate limits and serves free cached answers", async () => {
    const jev = fakeJev(reply("group", GENERIC_KEY));
    const limited = testEnv({ PER_INSTALL_PER_DAY: "1" });
    expect((await handle(request({ name: "один" }), limited, deps(jev.fetcher))).status).toBe(200);
    expect((await handle(request({ name: "один" }), limited, deps(jev.fetcher))).status).toBe(200);
    expect((await handle(request({ name: "два" }), limited, deps(jev.fetcher))).status).toBe(429);
    const ipLimit = testEnv({ PER_IP_PER_MINUTE: "1" });
    expect((await handle(request({ name: "три" }), ipLimit, deps(jev.fetcher))).status).toBe(429);
    expect((await handle(request({ name: "три" }, { ip: "198.51.100.1" }), ipLimit, deps(jev.fetcher))).status).toBe(
      200,
    );
    expect(
      (
        await handle(
          request({ name: "четыре" }, { ip: "198.51.100.2" }),
          testEnv({ GLOBAL_PER_MINUTE: "1" }),
          deps(jev.fetcher),
        )
      ).status,
    ).toBe(429);
    expect((await handle(request({ name: "два" }), limited, deps(jev.fetcher, NOW + 86400000))).status).toBe(200);
  });

  it("enforces monthly spend across days at the full two-stage reservation", async () => {
    const jev = fakeJev(reply("group", GENERIC_KEY));
    const tight = testEnv({ MONTHLY_BUDGET_USD: usd(4 * attemptMicros() + 40) });
    expect((await handle(request({ name: "один" }), tight, deps(jev.fetcher))).status).toBe(200);
    expect((await handle(request({ name: "два" }), tight, deps(jev.fetcher, NOW + 86400000))).status).toBe(503);
    expect((await handle(request({ name: "три" }), tight, deps(jev.fetcher, Date.UTC(2026, 10, 1)))).status).toBe(200);
  });

  it("charges unreadable replies conservatively and refunds rejected overloads", async () => {
    const malformed = fakeJev(new Response("not JSON"));
    expect((await handle(request({ name: "один" }), testEnv(), deps(malformed.fetcher))).status).toBe(503);
    expect(malformed.calls).toHaveLength(1);
    expect((await usage()).dayMicros).toBe(attemptMicros());
    const overloaded = fakeJev(new Response("busy", { status: 529 }), reply("group", GENERIC_KEY));
    expect((await handle(request({ name: "два" }), testEnv(), deps(overloaded.fetcher))).status).toBe(200);
    expect((await usage()).dayMicros).toBe(attemptMicros() + 42);
    const stalled = new Response(
      new ReadableStream({
        start(controller) {
          controller.error(Object.assign(new Error("timed out"), { name: "TimeoutError" }));
        },
      }),
    );
    const delayed = fakeJev(stalled, reply("group", GENERIC_KEY));
    expect((await handle(request({ name: "три" }), testEnv(), deps(delayed.fetcher))).status).toBe(200);
    expect((await usage()).dayMicros).toBe(2 * attemptMicros() + 84);
  });

  it("reapplies icon and price thresholds to cached results", async () => {
    const jev = fakeJev(
      reply("group", groupFor(guitar()), 0.9, 1000, { choice: "rub_5000", confidence: 0.4 }),
      reply("icon", guitar(), 0.7),
    );
    await handle(request({ name: "гитара", currency: "RUB" }), testEnv(), deps(jev.fetcher));
    expect(
      await body(
        await handle(
          request({ name: "гитара", currency: "RUB" }),
          testEnv({ MIN_CONFIDENCE: "0.8", MIN_PRICE_CONFIDENCE: "0.5" }),
          deps(jev.fetcher),
        ),
      ),
    ).toEqual({ emoji: null, confidence: 0.7, price: null, priceConfidence: 0.4, alternatives: ["🎸"] });
    expect(jev.calls).toHaveLength(2);
  });
});

describe("shared request deadline", () => {
  it("does not begin a retry after the shared deadline and keeps prior-stage usage", async () => {
    const jev = fakeJev(reply("group", groupFor(guitar())), new Response("busy", { status: 529 }));
    // The deadline passes during the backoff however slow the machine is, and only it can end the backoff.
    const deadline = new AbortController();
    const timeout = vi
      .spyOn(AbortSignal, "timeout")
      .mockImplementation((ms) => (ms === 5000 ? deadline : new AbortController()).signal);
    try {
      await expect(
        chooseIcon("guitar", {
          apiKey: "test-key",
          model: "jev-1.14.0",
          attemptTimeoutMs: 3000,
          maxAttempts: 2,
          totalTimeoutMs: 5000,
          fetcher: jev.fetcher,
          sleep: () => {
            deadline.abort();
            return new Promise(() => {});
          },
        }),
      ).rejects.toMatchObject({ inputTokens: 1000, unknownUsageAttempts: 0 });
    } finally {
      timeout.mockRestore();
    }
    expect(deadline.signal.aborted).toBe(true);
    expect(jev.calls).toHaveLength(2);
  });

  it("accumulates an unknown first attempt and a malformed second-stage answer with known usage", async () => {
    const jev = fakeJev(
      new Error("network"),
      reply("group", groupFor(guitar())),
      reply("icon", "not_asked", 0.9, 2500),
    );
    expect((await handle(request({ name: "guitar" }), testEnv(), deps(jev.fetcher))).status).toBe(503);
    expect((await usage()).dayMicros).toBe(147 + attemptMicros());
    expect((await usage()).cachedAnswers).toBe(0);
  });
});
