/// <reference types="vite/client" />
import { describe, expect, it } from "vitest";
import {
  GENERIC_KEY as GENERATOR_GENERIC_KEY,
  MAX_CHOICE_OPTIONS,
  MAX_EMOJI_VERSION,
  SUBGROUP_NOTES,
  SUBGROUP_SPLITS,
  buildCatalog,
  catalogSubgroup,
  catalogVersion,
  generateModule,
  iconKey,
  isEligible,
  mergeAnnotations,
  parseEmojiTest,
  sha256,
  sortLetter,
  exampleIcons,
  subgroupKey,
  type Annotations,
  type Sources,
} from "../scripts/build-cldr-catalog";
import { CATALOG_VERSION, GENERIC_KEY, ICONS, SUBGROUPS, describeIcon } from "../src/cldr-catalog";
import { emojiCriteria as iconCriteria, groupCriteria as subgroupCriteria } from "../src/catalog";
import committedModule from "../src/cldr-catalog.ts?raw";
import emojiTest from "../eval/data/emoji-test.txt?raw";
import { MAX_STAGE_TWO_QUESTIONS, SPLIT_SIBLINGS, jevRequestBody } from "../src/jev";
import cldrEn from "../eval/data/cldr-en.json";
import cldrRu from "../eval/data/cldr-ru.json";
import cldrDerivedEn from "../eval/data/cldr-derived-en.json";
import cldrDerivedRu from "../eval/data/cldr-derived-ru.json";

type BaseFile = Parameters<typeof mergeAnnotations>[0];
type DerivedFile = Parameters<typeof mergeAnnotations>[1];
const sources: Sources = {
  emojiTest,
  en: mergeAnnotations(cldrEn as unknown as BaseFile, cldrDerivedEn as unknown as DerivedFile),
  ru: mergeAnnotations(cldrRu as unknown as BaseFile, cldrDerivedRu as unknown as DerivedFile),
};

const withoutNone = Object.entries(ICONS).filter(([key]) => key !== GENERIC_KEY);
const graphemes = (text: string) =>
  [...new Intl.Segmenter("en", { granularity: "grapheme" }).segment(text)].map((s) => s.segment);
const codepointsOf = (emoji: string) => [...emoji].map((c) => c.codePointAt(0)!);

describe("regeneration", () => {
  it("is deterministic and matches the committed src/cldr-catalog.ts", async () => {
    const first = await generateModule(sources);
    expect(await generateModule(structuredClone(sources))).toBe(first);
    // If this fails: node --experimental-strip-types scripts/build-cldr-catalog.ts
    expect(committedModule).toBe(first);
  });

  it("exports the catalog it was built from", async () => {
    const catalog = await buildCatalog(sources);
    expect(ICONS).toEqual(catalog.icons);
    expect(SUBGROUPS).toEqual(catalog.subgroups);
    expect(CATALOG_VERSION).toBe(catalog.version);
    expect(GENERIC_KEY).toBe(GENERATOR_GENERIC_KEY);
    expect(GENERIC_KEY).toBe("none");
  });

  it("derives the version from the content hash", async () => {
    const catalog = await buildCatalog(sources);
    expect(CATALOG_VERSION).toMatch(/^cldr-[0-9a-f]{12}$/);
    expect(await catalogVersion(catalog.icons, catalog.subgroups)).toBe(CATALOG_VERSION);

    const changedKeyword = structuredClone(catalog);
    changedKeyword.icons.e_1f381.en.keywords.push("extra");
    expect(await catalogVersion(changedKeyword.icons, changedKeyword.subgroups)).not.toBe(CATALOG_VERSION);
    const changedDescription = structuredClone(catalog);
    changedDescription.subgroups.event.description += " ";
    expect(await catalogVersion(changedDescription.icons, changedDescription.subgroups)).not.toBe(CATALOG_VERSION);
  });

  it("hashes with SHA-256", async () => {
    expect(await sha256("abc")).toBe("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    expect(await sha256("")).toBe("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    expect(await sha256("a".repeat(1000))).toBe("41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3");
  });
});

describe("emoji version cap", () => {
  const line = (version: string, codepoint: string) =>
    `${codepoint} ; fully-qualified # x E${version} name`;

  it("keeps entries up to MAX_EMOJI_VERSION and drops newer ones", () => {
    expect(MAX_EMOJI_VERSION).toBe(16.0);
    const text = [line("15.1", "1F600"), line("16.0", "1FAE9"), line("17.0", "1FAC8"), line("100.0", "1FAEA")].join("\n");
    expect(parseEmojiTest(text).map((e) => e.codepoints[0])).toEqual([0x1f600, 0x1fae9]);
  });

  it("fails loudly on a fully-qualified line without a version marker", () => {
    expect(() => parseEmojiTest("1F600 ; fully-qualified # x name")).toThrow(/E<major>\.<minor>/);
  });

  it("leaves nothing newer than Emoji 16.0 in the committed catalog", () => {
    const newer = [0x1f6d8, 0x1fa8a, 0x1fa8e, 0x1fac8, 0x1facd, 0x1fadd, 0x1faea, 0x1faef]; // Emoji 17.0
    for (const [, icon] of withoutNone) expect(newer.some((c) => codepointsOf(icon.emoji).includes(c))).toBe(false);
  });
});

describe("eligibility", () => {
  const people = withoutNone.filter(([, i]) => i.group === "People & Body").map(([, i]) => i.emoji);

  it("keeps every group except components, with faces, people, symbols and flags", () => {
    const groups = new Set(withoutNone.map(([, icon]) => icon.group));
    expect([...groups].sort()).toEqual([
      "Activities",
      "Animals & Nature",
      "Flags",
      "Food & Drink",
      "Objects",
      "People & Body",
      "Smileys & Emotion",
      "Symbols",
      "Travel & Places",
    ]);
    const emoji = new Set(withoutNone.map(([, icon]) => icon.emoji));
    for (const expected of ["😂", "🤡", "🧡", "🧑‍⚕️", "🧑‍🎓", "🎅", "🧑‍🧑‍🧒", "♈", "♻️", "5️⃣", "🇯🇵", "🇷🇺", "🏴󠁧󠁢󠁳󠁣󠁴󠁿", "🏁", "🐈‍⬛", "❤️‍🔥"]) {
      expect(emoji.has(expected), expected).toBe(true);
    }
  });

  it("drops skin tones, hair styles and gendered duplicates of a kept neutral person", () => {
    for (const [, icon] of withoutNone) {
      const codepoints = codepointsOf(icon.emoji);
      expect(codepoints.filter((c) => c >= 0x1f3fb && c <= 0x1f3ff), icon.emoji).toEqual([]);
      expect(codepoints.filter((c) => c >= 0x1f9b0 && c <= 0x1f9b3), icon.emoji).toEqual([]);
      if (codepoints.includes(0x200d)) {
        expect(codepoints.some((c) => [0x2640, 0x2642, 0x1f468, 0x1f469].includes(c)), icon.emoji).toBe(false);
      }
    }
    for (const dropped of ["👨", "👩", "👦", "👧", "👴", "👵", "👫", "👬", "👭", "🤶", "🧑‍🎄", "🫃", "🫄"]) {
      expect(people, dropped).not.toContain(dropped);
    }
    for (const kept of ["🧑", "🧒", "🧓", "🧑‍🤝‍🧑", "🎅", "🤰", "👸", "🤴", "💃", "🕺"]) expect(people, kept).toContain(kept);
    // The gender signs themselves are symbols and stay.
    expect(withoutNone.map(([, i]) => i.emoji)).toEqual(expect.arrayContaining(["♀️", "♂️"]));
  });

  it("flags the cases directly", () => {
    const entry = (hex: string, group: string) => ({ codepoints: hex.split(" ").map((h) => parseInt(h, 16)), group });
    expect(isEligible(entry("1F381", "Activities"))).toBe(true);
    expect(isEligible(entry("1F600", "Smileys & Emotion"))).toBe(true);
    expect(isEligible(entry("2764 FE0F 200D 1F525", "Smileys & Emotion"))).toBe(true); // ZWJ heart on fire
    expect(isEligible(entry("1F9D1 200D 2695 FE0F", "People & Body"))).toBe(true); // health worker
    expect(isEligible(entry("1F1E9 1F1EA", "Flags"))).toBe(true);
    expect(isEligible(entry("1F4AF", "Symbols"))).toBe(true);
    expect(isEligible(entry("2640 FE0F", "Symbols"))).toBe(true);
    expect(isEligible(entry("1F44D 1F3FD", "People & Body"))).toBe(false); // skin tone
    expect(isEligible(entry("1F9D1 200D 1F9B0", "People & Body"))).toBe(false); // hair style
    expect(isEligible(entry("1F3C3 200D 2640 FE0F", "People & Body"))).toBe(false); // woman running
    expect(isEligible(entry("1F468 200D 2695 FE0F", "People & Body"))).toBe(false); // man health worker
    expect(isEligible(entry("1F468 200D 1F469 200D 1F467", "People & Body"))).toBe(false); // family: man, woman, girl
    expect(isEligible(entry("1F6B6 200D 27A1 FE0F", "People & Body"))).toBe(false); // person walking facing right
    expect(isEligible(entry("1F468", "People & Body"))).toBe(false); // man
    expect(isEligible(entry("1F44D", "Component"))).toBe(false);
  });
});

describe("split subgroups", () => {
  it("splits country flags by the English name, into parts that fit one question", () => {
    expect(Object.keys(SUBGROUP_SPLITS)).toEqual(["country-flag"]);
    const a = SUBGROUPS.country_flag_a_l;
    const m = SUBGROUPS.country_flag_m_z;
    expect([a.keys.length, m.keys.length]).toEqual([136, 123]);
    for (const key of a.keys) expect(sortLetter(ICONS[key].en.tts) <= "L", ICONS[key].en.tts).toBe(true);
    for (const key of m.keys) expect(sortLetter(ICONS[key].en.tts) >= "M", ICONS[key].en.tts).toBe(true);
    expect(SUBGROUPS.country_flag).toBeUndefined();
    expect(ICONS[iconKey(codepointsOf("🇩🇪"))].subgroup).toBe("country-flag-a-l");
    expect(ICONS[iconKey(codepointsOf("🇷🇺"))].subgroup).toBe("country-flag-m-z");
  });

  it("sorts names by their first letter without prefix or diacritics", () => {
    expect(sortLetter("flag: Åland Islands")).toBe("A");
    expect(sortLetter("flag: Türkiye")).toBe("T");
    expect(sortLetter("flag: St. Kitts & Nevis")).toBe("S");
    expect(sortLetter("Lime")).toBe("L");
    const en = (tts: string) => ({ tts, keywords: [] });
    expect(catalogSubgroup("country-flag", en("flag: Lithuania"))).toBe("country-flag-a-l");
    expect(catalogSubgroup("country-flag", en("flag: Madagascar"))).toBe("country-flag-m-z");
    expect(catalogSubgroup("event", en("wrapped gift"))).toBe("event");
  });
});

describe("entries", () => {
  it("has a stable ASCII key per fully-qualified emoji, derived from its codepoints", () => {
    const qualified = new Set(parseEmojiTest(emojiTest).map((e) => e.emoji));
    for (const [key, icon] of withoutNone) {
      expect(key).toMatch(/^e_[0-9a-f]+(_[0-9a-f]+)*$/);
      expect(key).toBe(iconKey(codepointsOf(icon.emoji)));
      expect(qualified.has(icon.emoji)).toBe(true);
    }
    expect(iconKey([0x1f381])).toBe("e_1f381");
    expect(iconKey([0x2764, 0xfe0f])).toBe("e_2764_fe0f");
  });

  it("is one grapheme per emoji and keeps FE0F where Unicode requires it", () => {
    for (const [key, icon] of withoutNone) {
      expect(graphemes(icon.emoji), key).toEqual([icon.emoji]);
      // GiftEmoji.validated: emoji base; text-default bases require an emoji presentation selector (or a keycap).
      const first = [...icon.emoji][0];
      expect(/\p{Emoji}/u.test(first), key).toBe(true);
      expect(/\p{Emoji_Presentation}/u.test(first) || icon.emoji.includes("\uFE0F"), key).toBe(true);
      if (first.codePointAt(0)! < 0x80) expect(icon.emoji, key).toContain("\u20E3");
    }
    expect(ICONS.e_2764_fe0f.emoji).toBe("❤️");
    expect(ICONS.e_2708_fe0f.emoji).toBe("✈️");
    expect(ICONS.e_1f381.emoji).toBe("\u{1F381}");
    // The 233 emoji with a text-default part (✈️, ☀️, 5️⃣, 🏳️‍🌈, ...) keep the selector that makes them emoji.
    const selected = withoutNone.filter(([, icon]) => icon.emoji.includes("\uFE0F"));
    expect(selected.length).toBe(233);
    for (const [key, icon] of selected) expect(key, icon.emoji).toMatch(/_fe0f(_|$)/);
  });

  it("carries the group, subgroup, and CLDR en/ru names and all keywords, including for emoji CLDR stores without FE0F", () => {
    for (const [key, icon] of withoutNone) {
      expect(icon.group, key).not.toBe("");
      expect(icon.en.tts, key).not.toBe("");
      expect(icon.ru.tts, key).not.toBe("");
      expect(icon.en.keywords.length, key).toBeGreaterThan(0);
      expect(icon.ru.keywords.length, key).toBeGreaterThan(0);
      const table = (annotations: Annotations) => annotations[icon.emoji] ?? annotations[icon.emoji.replace(/️/g, "")];
      expect(icon.en.keywords, key).toEqual(table(sources.en).default);
      expect(icon.ru.keywords, key).toEqual(table(sources.ru).default);
      expect(icon.en.tts, key).toBe(table(sources.en).tts![0]);
      expect(icon.ru.tts, key).toBe(table(sources.ru).tts![0]);
    }
    expect(ICONS.e_1f381).toMatchObject({
      group: "Activities",
      subgroup: "event",
      en: { tts: "wrapped gift" },
      ru: { tts: "подарок" },
    });
    expect(ICONS.e_1f381.en.keywords).toContain("present");
    // The benchmark loader found no annotation for ❤️ because CLDR's key is "❤".
    expect(ICONS.e_2764_fe0f.ru.tts).toBe("алое сердце");
    expect(ICONS.e_2764_fe0f.en.keywords).toEqual(["emotion", "heart", "love", "red"]);
    // Country flags and keycaps have only CLDR's derived names.
    expect(ICONS[iconKey(codepointsOf("🇯🇵"))]).toMatchObject({ en: { tts: "flag: Japan" }, ru: { tts: "флаг: Япония" } });
    expect(ICONS.e_23_fe0f_20e3.en.tts).toBe("keycap: #");
  });

  it("includes none as a generic 🎁 outside every subgroup", () => {
    expect(ICONS.none.emoji).toBe("🎁");
    expect(Object.keys(ICONS)[0]).toBe("none");
    for (const subgroup of Object.values(SUBGROUPS)) expect(subgroup.keys).not.toContain("none");
  });
});

describe("counts", () => {
  it("matches the Unicode 16 data: 1,690 emoji in 99 subgroups, at most 136 per subgroup", () => {
    expect(withoutNone.length).toBe(1690);
    expect(Object.keys(ICONS).length).toBe(1691);
    expect(Object.keys(SUBGROUPS).length).toBe(99);
    expect(Math.max(...Object.values(SUBGROUPS).map((s) => s.keys.length))).toBe(136);
    expect(new Set(withoutNone.map(([, i]) => i.subgroup)).size).toBe(99);
  });

  it("puts every icon in exactly one subgroup, in CLDR order", () => {
    const listed = Object.values(SUBGROUPS).flatMap((s) => s.keys);
    expect(listed.length).toBe(withoutNone.length);
    expect(new Set(listed).size).toBe(listed.length);
    expect(new Set(listed)).toEqual(new Set(withoutNone.map(([key]) => key)));
    for (const [id, subgroup] of Object.entries(SUBGROUPS)) {
      expect(id).toBe(subgroupKey(subgroup.subgroup));
      expect(id).toMatch(/^[a-z0-9_]+$/);
      for (const key of subgroup.keys) {
        expect(ICONS[key].subgroup).toBe(subgroup.subgroup);
        expect(ICONS[key].group).toBe(subgroup.group);
      }
    }
  });
});

describe("subgroup descriptions", () => {
  it("are uniform, bilingual, and exist for exactly the subgroups in the catalog", () => {
    expect(Object.keys(SUBGROUP_NOTES).sort()).toEqual(
      Object.values(SUBGROUPS)
        .map((s) => s.subgroup)
        .sort(),
    );
    for (const [id, subgroup] of Object.entries(SUBGROUPS)) {
      expect(subgroup.description, id).toMatch(
        /^Includes: [^;|]+; excludes: [^;|]+; examples: [^|]+ \| Включает: [^;|]+; не включает: [^;|]+; примеры: [^|]+$/,
      );
      const note = SUBGROUP_NOTES[subgroup.subgroup];
      const shown = exampleIcons(
        subgroup.subgroup,
        subgroup.keys.map((key) => ICONS[key]),
      );
      const name = (tts: string) => (note.namesOnly ? tts.replace(/^[^:]+: /, "") : tts);
      expect(subgroup.description, id).toContain(`examples: ${shown.map((icon) => name(icon.en.tts)).join(", ")} | `);
      expect(subgroup.description.endsWith(`примеры: ${shown.map((icon) => name(icon.ru.tts)).join(", ")}`), id).toBe(
        true,
      );
    }
  });

  it("lists every name unless a note picks its examples, and flags without their prefix", () => {
    const picked = Object.entries(SUBGROUP_NOTES).filter(([, note]) => note.examples !== undefined);
    for (const [name, note] of picked) {
      const icons = SUBGROUPS[subgroupKey(name)].keys.map((key) => ICONS[key]);
      expect(exampleIcons(name, icons).length, name).toBe(note.examples!.length);
      expect(note.examples!.length, name).toBeLessThan(icons.length);
    }
    // Subgroups from the 899-emoji catalog with the same members keep every name, as benchmarked.
    expect(SUBGROUP_NOTES["food-prepared"].examples).toBeUndefined();
    expect(SUBGROUPS.food_prepared.keys.every((key) => SUBGROUPS.food_prepared.description.includes(ICONS[key].en.tts))).toBe(
      true,
    );
    expect(SUBGROUPS.country_flag_a_l.description).toContain("examples: China, Germany, Georgia, Italy | ");
    expect(SUBGROUPS.country_flag_m_z.description).toContain("Россия");
    expect(SUBGROUPS.country_flag_m_z.description).not.toContain("флаг: ");
  });

  it("fails on an example that is not in its subgroup", () => {
    const icon = ICONS.e_1f600;
    expect(() => exampleIcons("face-smiling", [icon])).not.toThrow();
    expect(() => exampleIcons("face-smiling", [ICONS.e_1f602])).toThrow(/examples of subgroup "face-smiling"/);
  });

  it("makes the generator fail rather than ship a subgroup without a description", async () => {
    const withNew = { ...sources, emojiTest: emojiTest.replace("# subgroup: event", "# subgroup: brand-new-subgroup") };
    await expect(buildCatalog(withNew)).rejects.toThrow(/no description for subgroup "brand-new-subgroup"/);
  });

  it("fails on a missing CLDR annotation", async () => {
    const en = { ...sources.en };
    delete en["🎁"];
    await expect(buildCatalog({ ...sources, en })).rejects.toThrow(/no English CLDR annotation for 🎁/);
    const ru = { ...sources.ru };
    delete ru["🎁"];
    await expect(buildCatalog({ ...sources, ru })).rejects.toThrow(/no Russian CLDR annotation for 🎁/);
  });
});

describe("split siblings", () => {
  it("pairs real subgroups both ways", () => {
    for (const [half, other] of Object.entries(SPLIT_SIBLINGS)) {
      expect(Object.hasOwn(SUBGROUPS, half) && Object.hasOwn(SUBGROUPS, other)).toBe(true);
      expect(SPLIT_SIBLINGS[other]).toBe(half);
    }
  });
});

describe("criteria", () => {
  it("keeps stage 1 within the Choice limit, with none", () => {
    const options = subgroupCriteria();
    expect(Object.keys(options).length).toBe(Object.keys(SUBGROUPS).length + 1);
    expect(Object.keys(options).length).toBeLessThanOrEqual(MAX_CHOICE_OPTIONS);
    expect(options.none).toBeTruthy();
    for (const [key, description] of Object.entries(options)) {
      expect(key).toMatch(/^[a-z0-9_]+$/);
      expect(description.length).toBeGreaterThan(0);
    }
    expect(options.animal_mammal).toBe(SUBGROUPS.animal_mammal.description);
  });

  it("keeps every stage 2 within the Choice limit, with none", () => {
    for (const [id, subgroup] of Object.entries(SUBGROUPS)) {
      const options = iconCriteria(id);
      expect(Object.keys(options)).toEqual([...subgroup.keys, "none"]);
      expect(Object.keys(options).length).toBeLessThanOrEqual(MAX_CHOICE_OPTIONS);
    }
    expect(Math.max(...Object.keys(SUBGROUPS).map((id) => Object.keys(iconCriteria(id)).length))).toBe(137);
    expect(() => iconCriteria("no_such_subgroup")).toThrow("unknown subgroup");
  });

  // Jev rejects a question above 32k tokens (64k per request): https://docs.typesafe.ai/models#context-length.
  // Live on 2026-12-07 a 51,514-character group question plus the price question used 26,659 input tokens (about 0.51
  // per character), so 52,000 characters keep the group question near 27k tokens.
  it("keeps the stage-1 group question below Jev's 32k-token limit per question", () => {
    const { questions } = jevRequestBody("выпрямитель для волос", "jev-1.14.0", "RUB");
    expect("group" in questions && JSON.stringify(questions.group).length).toBeLessThanOrEqual(52_000);
  });

  it("keeps the largest stage-2 request, four subgroups' questions, well below the limits", () => {
    const sizes = Object.keys(SUBGROUPS)
      .map((id) => ({ id, size: JSON.stringify(jevRequestBody("x", "jev-1.14.0", undefined, [id]).questions).length }))
      .sort((a, b) => b.size - a.size);
    expect(sizes.slice(0, 2).map(({ id }) => id).sort()).toEqual(["country_flag_a_l", "country_flag_m_z"]);
    const largest = sizes.slice(0, MAX_STAGE_TWO_QUESTIONS).map(({ id }) => id);
    const four = jevRequestBody("флаг", "jev-1.14.0", undefined, largest).questions;
    expect("icon" in four && JSON.stringify(four.icon).length).toBeLessThanOrEqual(26_000);
    expect(JSON.stringify(four).length).toBeLessThanOrEqual(52_000);
  });

  it("describes an icon by its names and keywords in both languages", () => {
    expect(describeIcon(ICONS.e_1f381)).toBe(
      "wrapped gift: birthday, bow, box, celebration, christmas, gift, present, surprise, wrapped | подарок: бант, бантик, год, день, коробка, новый, праздник, рождения, Рождество",
    );
    expect(describeIcon(ICONS.e_1f381, 2)).toBe(
      "wrapped gift: birthday, bow | подарок: " + ICONS.e_1f381.ru.keywords.slice(0, 2).join(", "),
    );
    expect(iconCriteria("event").e_1f381).toBe(describeIcon(ICONS.e_1f381));
  });
});
