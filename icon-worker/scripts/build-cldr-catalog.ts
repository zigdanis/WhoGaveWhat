// Builds src/cldr-catalog.ts: every Unicode emoji that can plausibly depict a gift or its theme, with its Unicode
// group and subgroup and its CLDR English and Russian names and keywords. Used by the two-stage icon picker: stage 1
// picks a subgroup from SUBGROUPS, stage 2 picks an emoji inside it.
//
// Usage (from icon-worker/): node --experimental-strip-types scripts/build-cldr-catalog.ts [--check]
//   no flag   rewrite src/cldr-catalog.ts from eval/data/{emoji-test.txt,cldr-*.json}
//   --check   exit 1 when src/cldr-catalog.ts differs from what the data would generate
//
// Everything above `main` is pure (no Node imports) so the tests can import it inside the Worker test runtime.

export interface LocalizedName {
  /** CLDR short name ("text-to-speech" name), e.g. "wrapped gift" / "подарок". */
  tts: string;
  /** All CLDR keywords for the emoji in that language. */
  keywords: string[];
}

export interface CatalogIcon {
  /** Fully-qualified emoji, variation selectors kept. */
  emoji: string;
  /**
   * Unicode group and subgroup from emoji-test.txt (or the SUBGROUP_SPLITS part of a split subgroup); empty for the
   * generic option.
   */
  group: string;
  subgroup: string;
  en: LocalizedName;
  ru: LocalizedName;
}

export interface CatalogSubgroup {
  group: string;
  subgroup: string;
  /** ICONS keys in CLDR order. */
  keys: string[];
  /** Bilingual inclusion / exclusion / examples text for the stage-1 question. */
  description: string;
}

export interface Catalog {
  version: string;
  icons: Record<string, CatalogIcon>;
  subgroups: Record<string, CatalogSubgroup>;
}

export interface Annotation {
  default?: string[];
  tts?: string[];
}
export type Annotations = Record<string, Annotation>;

export interface Sources {
  /** Contents of eval/data/emoji-test.txt. */
  emojiTest: string;
  /**
   * `annotations.annotations` of eval/data/cldr-en.json and cldr-ru.json, merged over `annotationsDerived.annotations`
   * of cldr-derived-en.json and cldr-derived-ru.json (names CLDR derives for country and subdivision flags and keycaps).
   */
  en: Annotations;
  ru: Annotations;
}

/** Jev Choice takes at most 255 options; stage 1 has one per subgroup plus the generic one. */
export const MAX_CHOICE_OPTIONS = 255;
export const GENERIC_KEY = "none";
export const GENERIC_EMOJI = "🎁";

const FE0F = /️/g;
const SKIPPED_GROUPS = new Set(["Component"]);

// ---------- parsing and eligibility ----------

export interface EmojiTestEntry {
  codepoints: number[];
  emoji: string;
  group: string;
  subgroup: string;
}

/**
 * Newest Emoji version the catalog may contain. It matches the app's minimum iOS (18.4), which renders Emoji 16.0 at
 * most; a newer emoji would show as a missing-glyph box there. A refreshed emoji-test.txt cannot pull in anything newer.
 */
export const MAX_EMOJI_VERSION = 16.0;

/** The `E<major>.<minor>` marker of an emoji-test.txt line (`# 😀 E1.0 grinning face`) as a number, e.g. 15.1. */
function emojiVersionOf(line: string): number {
  const match = /#\s+\S+\s+E(\d+)\.(\d+)\s/.exec(line);
  if (!match) throw new Error(`emoji-test.txt line has no E<major>.<minor> marker: ${line}`);
  return Number(`${match[1]}.${match[2]}`);
}

/**
 * Every fully-qualified entry of emoji-test.txt up to MAX_EMOJI_VERSION, in CLDR order, with its group and subgroup.
 * (The minor version is compared as a decimal, which holds while minors stay below 10.)
 */
export function parseEmojiTest(text: string): EmojiTestEntry[] {
  const entries: EmojiTestEntry[] = [];
  let group = "";
  let subgroup = "";
  for (const line of text.split("\n")) {
    if (line.startsWith("# group:")) group = line.slice("# group:".length).trim();
    else if (line.startsWith("# subgroup:")) subgroup = line.slice("# subgroup:".length).trim();
    else if (line.includes("; fully-qualified")) {
      if (emojiVersionOf(line) > MAX_EMOJI_VERSION) continue;
      const codepoints = line
        .split(";")[0]
        .trim()
        .split(/\s+/)
        .map((hex) => parseInt(hex, 16));
      entries.push({ codepoints, emoji: String.fromCodePoint(...codepoints), group, subgroup });
    }
  }
  return entries;
}

const ZWJ = 0x200d;
const isSkinTone = (codepoint: number) => codepoint >= 0x1f3fb && codepoint <= 0x1f3ff;
/** Red, curly, white and bald hair components (man: red hair, …). */
const isHairStyle = (codepoint: number) => codepoint >= 0x1f9b0 && codepoint <= 0x1f9b3;
const FEMALE_SIGN = 0x2640;
const MALE_SIGN = 0x2642;
const MAN = 0x1f468;
const WOMAN = 0x1f469;
const RIGHT_ARROW = 0x27a1;
/**
 * Single gendered people whose gender-neutral counterpart stays in the catalog: man, woman, boy, girl, old man,
 * old woman (person, child, older person), the three couples holding hands (people holding hands), Mrs. Claus and
 * mx claus (Santa Claus), and pregnant man and pregnant person (pregnant woman, kept for maternity gifts).
 */
const GENDERED_DUPLICATES = new Set([
  "1f468",
  "1f469",
  "1f466",
  "1f467",
  "1f474",
  "1f475",
  "1f46b",
  "1f46c",
  "1f46d",
  "1f936",
  "1f9d1_200d_1f384",
  "1fac3",
  "1fac4",
]);

/**
 * Whether an emoji can depict a gift or its theme. Everything except the Component group, skin-tone and hair-style
 * variants, and near-duplicates of a kept emoji: gendered ZWJ variants (♀/♂ sequences and man/woman sequences, whose
 * neutral person form exists), people "facing right", and GENDERED_DUPLICATES.
 */
export function isEligible(entry: Pick<EmojiTestEntry, "codepoints" | "group"> & { subgroup?: string }): boolean {
  const { codepoints, group } = entry;
  if (SKIPPED_GROUPS.has(group)) return false;
  if (codepoints.some((codepoint) => isSkinTone(codepoint) || isHairStyle(codepoint))) return false;
  if (codepoints.includes(ZWJ)) {
    if (codepoints.some((codepoint) => [FEMALE_SIGN, MALE_SIGN, MAN, WOMAN].includes(codepoint))) return false;
    if (group === "People & Body" && codepoints.includes(RIGHT_ARROW)) return false;
  }
  const bare = codepoints.filter((codepoint) => codepoint !== 0xfe0f);
  return !GENDERED_DUPLICATES.has(bare.map((codepoint) => codepoint.toString(16)).join("_"));
}

/**
 * Unicode subgroups too large for one Choice question, split into parts by the first letter of the English name
 * (without a "flag: " style prefix and diacritics), so a new emoji always lands in a predictable part. Each part is a
 * catalog subgroup of its own, with its own key and SUBGROUP_NOTES entry; `last` is the part's last letter.
 */
export const SUBGROUP_SPLITS: Record<string, { subgroup: string; last: string }[]> = {
  "country-flag": [
    { subgroup: "country-flag-a-l", last: "L" },
    { subgroup: "country-flag-m-z", last: "Z" },
  ],
};

/** "flag: Åland Islands" → "A". */
export function sortLetter(tts: string): string {
  const name = tts.includes(": ") ? tts.slice(tts.indexOf(": ") + 2) : tts;
  return (
    name
      .normalize("NFD")
      .replace(/[^A-Za-z]/g, "")
      .charAt(0)
      .toUpperCase() || "A"
  );
}

/** The catalog subgroup of an emoji: its Unicode subgroup, or the part of a split one its English name falls in. */
export function catalogSubgroup(subgroup: string, en: LocalizedName): string {
  const parts = SUBGROUP_SPLITS[subgroup];
  if (!parts) return subgroup;
  const letter = sortLetter(en.tts);
  return (parts.find((part) => letter <= part.last) ?? parts[parts.length - 1]).subgroup;
}

/** `e_` + lowercase hex codepoints, e.g. "e_1f381" for 🎁 and "e_2764_fe0f" for ❤️. Stable and ASCII. */
export const iconKey = (codepoints: number[]) => `e_${codepoints.map((c) => c.toString(16)).join("_")}`;

/** `animal-mammal` → `animal_mammal`, `sky & weather` → `sky_weather`. */
export const subgroupKey = (subgroup: string) => subgroup.replace(/[^a-z0-9]+/gi, "_").toLowerCase();

/** CLDR omits the variation selector in its annotation keys ("❤" not "❤️"), so fall back to the stripped form. */
const annotationFor = (table: Annotations, emoji: string): Annotation | undefined =>
  table[emoji] ?? table[emoji.replace(FE0F, "")];

function localized(table: Annotations, emoji: string, language: string): LocalizedName {
  const annotation = annotationFor(table, emoji);
  const tts = annotation?.tts?.[0];
  if (!tts || !annotation.default?.length) throw new Error(`no ${language} CLDR annotation for ${emoji}`);
  return { tts, keywords: [...annotation.default] };
}

// ---------- subgroup descriptions ----------

/** [includes, excludes, examples]. */
type Triplet = [string, string, string];
interface SubgroupNote {
  en: [string, string];
  ru: [string, string];
  /**
   * Lists only these emoji (in CLDR order) as examples instead of every CLDR name. For subgroups whose includes text
   * already says what they hold; it keeps the stage-1 question below Jev's 32k-token limit per question. Subgroups
   * from before the 1,690-emoji catalog keep their earlier examples, which were benchmarked.
   */
  examples?: string[];
  /** Lists "Germany" instead of "flag: Germany": the includes text already says what every example is. */
  namesOnly?: boolean;
}

/**
 * Stage-1 text per Unicode subgroup, always "Includes; excludes; examples" in English then Russian. The generator
 * fails when a subgroup of the catalog has no note here (and when a note matches no subgroup), so a Unicode update
 * that adds a subgroup cannot slip through without a description.
 */
export const SUBGROUP_NOTES: Record<string, SubgroupNote> = {
  "face-smiling": {
    en: ["smiling and laughing faces: joke gifts, comedy, a good mood", "objects"],
    ru: ["улыбающиеся и смеющиеся лица: шуточные подарки, юмор, хорошее настроение", "предметы"],
    examples: ["😀"],
  },
  "face-affection": {
    en: ["loving faces: romantic gifts with no better object", "hearts, flowers"],
    ru: ["влюблённые лица: романтика без точного предмета", "сердечки, цветы"],
    examples: ["🥰"],
  },
  "face-tongue": {
    en: ["yummy, tongue-out and money-mouth faces: treats, silly fun", "specific food"],
    ru: ["лица «вкусно», с языком и с деньгами: вкусняшки, дурачество", "конкретная еда"],
    examples: ["😋"],
  },
  "face-hand": {
    en: ["hugging, thinking and shushing faces: hugs, riddles, secrets", "puzzles, books"],
    ru: ["обнимающие, задумчивые и «тсс» лица: объятия, загадки, секреты", "пазлы, книги"],
    examples: ["🤗"],
  },
  "face-neutral-skeptical": {
    en: ["neutral and skeptical faces: ironic or so-so gifts", "objects"],
    ru: ["нейтральные и скептические лица: ироничные подарки", "предметы"],
    examples: ["😐"],
  },
  "face-sleepy": {
    en: ["sleepy faces: rest, a lazy day", "beds, pillows"],
    ru: ["сонные лица: отдых, ленивый день", "кровати, подушки"],
    examples: ["😪"],
  },
  "face-unwell": {
    en: ["sick faces: get-well gifts, a hangover kit", "medicine"],
    ru: ["больные лица: подарки «выздоравливай», набор от похмелья", "лекарства"],
    examples: ["😷"],
  },
  "face-hat": {
    en: ["cowboy, partying and disguised faces: party mood, Wild West", "party poppers, hats"],
    ru: ["лица ковбоя, на празднике и в маскировке: праздник, Дикий Запад", "хлопушки, шляпы"],
    examples: ["🥳"],
  },
  "face-glasses": {
    en: ["cool, nerd and monocle faces: cool or smart themes, a quiz", "glasses, books"],
    ru: ["лица в очках: «крутые» или умные темы, викторина", "очки, книги"],
    examples: ["😎"],
  },
  "face-concerned": {
    en: ["sad, crying and scared faces: sympathy, a horror quest", "objects"],
    ru: ["грустные, плачущие и испуганные лица: сочувствие, квест ужасов", "предметы"],
    examples: ["😢"],
  },
  "face-negative": {
    en: ["angry faces, devils and skulls: Halloween, rock, pirates", "weapons"],
    ru: ["злые лица, черти и черепа: Хэллоуин, рок, пираты", "оружие"],
    examples: ["😈"],
  },
  "face-costume": {
    en: ["robot toys and robots, also ghosts, aliens and clowns", "ordinary faces and emotions"],
    ru: ["игрушечные роботы и роботы, а также привидения, пришельцы и клоуны", "обычные лица и эмоции"],
    examples: ["🤖", "👻"],
  },
  "cat-face": {
    en: ["cat faces: gifts for cat lovers", "a real cat"],
    ru: ["кошачьи мордочки: подарки для кошатников", "настоящий кот"],
    examples: ["😺"],
  },
  "monkey-face": {
    en: ["no-evil monkeys: secrets, shy jokes", "real monkeys"],
    ru: ["обезьянки «не вижу, не слышу, не скажу»: секреты, шутки", "настоящие обезьяны"],
    examples: ["🙈"],
  },
  heart: {
    en: ["romantic hearts and love letters", "faces, kisses, feelings in general"],
    ru: ["романтические сердечки и любовные письма", "лица, поцелуи, эмоции вообще"],
    examples: ["💌", "💝", "💕", "❤️"],
  },
  emotion: {
    en: ["the kiss mark, also hundred points and speech bubbles", "hearts, faces, hand gestures"],
    ru: ["след поцелуя, а также сто баллов и облачка речи", "сердечки, лица, жесты руками"],
    examples: ["💋", "💯"],
  },
  "hand-fingers-open": {
    en: ["the waving hand and open hands", "other gestures, applause, people"],
    ru: ["машущая рука и раскрытые ладони", "другие жесты, аплодисменты, люди"],
    examples: ["👋"],
  },
  "hand-fingers-partial": {
    en: ["the OK hand gesture, victory and rock-on gestures", "other gestures, thumbs up, pointing"],
    ru: ["жест «окей», победа и «коза»", "другие жесты, большой палец, указывающие руки"],
    examples: ["👌", "✌️"],
  },
  "hand-single-finger": {
    en: ["pointing hands (up, down, left, right)", "thumbs, fists, open hands"],
    ru: ["указывающие руки (вверх, вниз, влево, вправо)", "большие пальцы, кулаки, открытые ладони"],
    examples: ["👈", "👉", "👆", "👇"],
  },
  "hand-fingers-closed": {
    en: ["thumbs up, thumbs down, the fist", "open hands, pointing, applause"],
    ru: ["большой палец вверх и вниз, кулак", "открытые ладони, указывающие руки, аплодисменты"],
    examples: ["👍", "👎", "👊"],
  },
  hands: {
    en: ["clapping, open and praying hands, the handshake", "single-hand gestures, people"],
    ru: ["хлопающие, раскрытые и молитвенные руки, рукопожатие", "жесты одной рукой, люди"],
    examples: ["👏", "👐", "🙏"],
  },
  "hand-prop": {
    en: ["nail polish and manicure, the writing hand", "lipstick, perfume, lotions, hair care"],
    ru: ["лак для ногтей и маникюр, пишущая рука", "помада, духи, кремы, уход за волосами"],
    examples: ["💅", "✍️"],
  },
  "body-parts": {
    en: ["eyes, ears, nose, mouth, tongue, foot, also muscles, brain and teeth", "medicine, people, faces"],
    ru: ["глаза, уши, нос, рот, язык, ступня, а также бицепс, мозг и зубы", "лекарства, люди, лица"],
    examples: ["🦶", "👂", "👃", "👀", "👁️", "👅", "👄"],
  },
  person: {
    en: ["baby and newborn care and baby supplies, also children and older people", "adult clothing, toys for older children"],
    ru: ["уход за младенцами и новорождёнными и детские принадлежности, а также дети и пожилые", "одежда для взрослых, игрушки для детей постарше"],
    examples: ["👶"],
  },
  "person-gesture": {
    en: ["people bowing and shrugging: apologies, help", "hand gestures"],
    ru: ["люди с поклоном и пожимающие плечами: извинения, помощь", "жесты рук"],
    examples: ["🙇"],
  },
  "person-role": {
    en: ["maternity and pregnancy care, also professions, royalty and weddings", "ordinary adult clothing and medical equipment"],
    ru: ["подарки и уход для беременных, а также профессии, королевские особы и свадьба", "обычная одежда и медицинское оборудование"],
    examples: ["🧑‍🎓", "👰", "🤰"],
  },
  "person-fantasy": {
    en: ["Santa Claus, angels, superheroes and fairy-tale people: costumes", "Christmas trees"],
    ru: ["Санта-Клаус, ангелы, супергерои и сказочные персонажи: костюмы", "ёлки"],
    examples: ["🎅"],
  },
  "person-activity": {
    en: ["body-care services and equipment for massage, hair care and sauna, also dancing and running", "cosmetics and hygiene products, furniture, hands"],
    ru: ["услуги и оборудование для массажа, ухода за волосами и сауны, а также танцы и бег", "косметика и средства гигиены, мебель, руки"],
    examples: ["💆", "💇", "🧖"],
  },
  "person-sport": {
    en: [
      "sporting activities and equipment represented by people doing sports",
      "balls, rackets and equipment with their own literal emoji, sports awards",
    ],
    ru: [
      "спортивные занятия и инвентарь, показанные людьми за спортом",
      "мячи, ракетки и инвентарь с собственным точным эмодзи, спортивные награды",
    ],
  },
  "person-resting": {
    en: ["bathing, yoga, rest and sleep-related gifts", "bathroom furniture and plumbing, soap and cosmetics"],
    ru: ["купание, йога, отдых и подарки для сна", "мебель и сантехника ванной, мыло и косметика"],
  },
  family: {
    en: ["couples: anniversaries, dates for two", "families with children"],
    ru: ["пары: годовщины, свидания для двоих", "семьи с детьми"],
    examples: ["💏", "💑"],
  },
  "person-symbol": {
    en: ["families, hugs, silhouettes, footprints: family gifts and photo sessions", "couples"],
    ru: ["семьи, объятия, силуэты, следы: семейные подарки и фотосессии", "пары"],
    examples: ["🫂"],
  },
  "animal-mammal": {
    en: ["pets, farm and wild mammals", "birds, fish, insects, reptiles, toys shaped as animals, pet food"],
    ru: [
      "домашние, сельскохозяйственные и дикие млекопитающие",
      "птицы, рыбы, насекомые, рептилии, игрушки-животные, корм для животных",
    ],
  },
  "animal-bird": {
    en: ["birds and poultry", "mammals, insects, eggs and chicken meat as food"],
    ru: ["птицы и домашняя птица", "млекопитающие, насекомые, яйца и мясо птицы как еда"],
  },
  "animal-amphibian": {
    en: ["the frog", "reptiles, fish, other animals"],
    ru: ["лягушка", "рептилии, рыбы, другие животные"],
  },
  "animal-reptile": {
    en: ["reptiles, dinosaurs and dragons", "mammals, fish, amphibians"],
    ru: ["рептилии, динозавры и драконы", "млекопитающие, рыбы, амфибии"],
  },
  "animal-marine": {
    en: [
      "sea animals, fish and seafood, whether living or edible",
      "boats, land mammals, meat and dishes without seafood",
    ],
    ru: [
      "морские животные, рыба и морепродукты, живые или съедобные",
      "лодки, сухопутные млекопитающие, мясо и блюда без морепродуктов",
    ],
  },
  "animal-bug": {
    en: ["insects, spiders and small crawling animals", "birds, reptiles, flowers"],
    ru: ["насекомые, пауки и мелкие ползающие животные", "птицы, рептилии, цветы"],
  },
  "plant-flower": {
    en: ["flowers and bouquets", "trees, houseplants, herbs, leaves, flower-shaped decorations"],
    ru: ["цветы и букеты", "деревья, комнатные растения, травы, листья, украшения в форме цветов"],
  },
  "plant-other": {
    en: ["trees, houseplants, cacti, seedlings, leaves, mushrooms, herbs", "flowers, vegetables, the Christmas tree"],
    ru: ["деревья, комнатные растения, кактусы, рассада, листья, грибы, травы", "цветы, овощи, новогодняя ёлка"],
  },
  "food-fruit": {
    en: ["fruit and berries, also tomato, olive and coconut", "vegetables, juice and fruit drinks, sweets with fruit"],
    ru: ["фрукты и ягоды, а также помидор, оливка и кокос", "овощи, соки и напитки, сладости с фруктами"],
  },
  "food-vegetable": {
    en: ["vegetables, legumes, nuts, garlic and ginger", "fruit, cooked dishes, mushrooms, houseplants"],
    ru: ["овощи, бобовые, орехи, чеснок и имбирь", "фрукты, готовые блюда, грибы, комнатные растения"],
  },
  "food-prepared": {
    en: [
      "bread, pastries, cheese, meat, eggs, pancakes, cooked savory dishes, fast food",
      "sweets and desserts, rice and noodle dishes, seafood, raw produce, drinks",
    ],
    ru: [
      "хлеб, выпечка, сыр, мясо, яйца, блины, готовые солёные блюда, фастфуд",
      "сладости и десерты, рис и лапша, морепродукты, сырые продукты, напитки",
    ],
  },
  "food-asian": {
    en: [
      "rice dishes, noodles and pasta, dumplings, takeout, moon cakes and fortune cookies",
      "bread, meat cuts, candy, drinks and chopsticks",
    ],
    ru: [
      "блюда из риса, лапша и паста, пельмени, еда навынос, лунные пряники и печенье с предсказанием",
      "хлеб, мясная нарезка, конфеты, напитки и палочки для еды",
    ],
  },
  "food-sweet": {
    en: ["cakes, pastries, ice cream, chocolate, candy, cookies, honey", "savory food, fruit, drinks, bread"],
    ru: ["торты, выпечка, мороженое, шоколад, конфеты, печенье, мёд", "солёная еда, фрукты, напитки, хлеб"],
  },
  drink: {
    en: [
      "coffee, tea, wine, beer, spirits, juice, milk, ice and other drinks and their glasses",
      "food, tableware, water in nature",
    ],
    ru: [
      "кофе, чай, вино, пиво, крепкий алкоголь, сок, молоко, лёд и другие напитки и бокалы",
      "еда, посуда, вода в природе",
    ],
  },
  dishware: {
    en: ["tableware, cutlery, jars and kitchen knives", "food and drinks themselves, household appliances"],
    ru: ["посуда, столовые приборы, банки и кухонные ножи", "сама еда и напитки, бытовая техника"],
  },
  "place-map": {
    en: ["globes, world maps and compasses", "mountains, beaches, buildings, vehicles"],
    ru: ["глобусы, карты мира и компасы", "горы, пляжи, здания, транспорт"],
  },
  "place-geographic": {
    en: ["landscapes: mountains, volcano, beach, desert, island, national park", "buildings, weather, vehicles, trees"],
    ru: ["ландшафты: горы, вулкан, пляж, пустыня, остров, национальный парк", "здания, погода, транспорт, деревья"],
  },
  "place-building": {
    en: [
      "houses, offices, shops, schools, hospitals, banks, hotels, castles, stadiums, landmarks, wedding venues",
      "places of worship, vehicles, landscapes, amusement parks",
    ],
    ru: [
      "дома, офисы, магазины, школы, больницы, банки, отели, замки, стадионы, достопримечательности, места свадеб",
      "места богослужений, транспорт, ландшафты, парки развлечений",
    ],
  },
  "place-religious": {
    en: ["places of worship", "ordinary buildings, religious symbols"],
    ru: ["места богослужений", "обычные здания, религиозные символы"],
  },
  "place-other": {
    en: [
      "fairground, tents, fountains, bridges, cityscapes, night and sunrise views",
      "buildings, vehicles, landscapes, weather",
    ],
    ru: [
      "парк аттракционов, палатки, фонтаны, мосты, городские пейзажи, ночь и рассвет",
      "здания, транспорт, ландшафты, погода",
    ],
  },
  "transport-ground": {
    en: [
      "cars, buses, trains, trams, bikes, scooters, trucks, skateboards, wheelchairs, traffic signs, fuel",
      "aircraft, ships, cable cars, buildings, toys",
    ],
    ru: [
      "машины, автобусы, поезда, трамваи, велосипеды, самокаты, грузовики, скейтборды, инвалидные коляски, дорожные знаки, топливо",
      "самолёты, корабли, канатные дороги, здания, игрушки",
    ],
  },
  "transport-water": {
    en: ["ships, boats and anchors", "cars, aircraft, sea animals, beaches"],
    ru: ["корабли, лодки и якоря", "машины, самолёты, морские животные, пляжи"],
  },
  "transport-air": {
    en: ["aircraft, rockets, parachutes, cable cars and satellites", "cars, ships, space as scenery, stars"],
    ru: ["самолёты, ракеты, парашюты, канатные дороги и спутники", "машины, корабли, космос как пейзаж, звёзды"],
  },
  hotel: {
    en: ["hotel services and luggage", "hotel buildings, beds, vehicles"],
    ru: ["гостиничные услуги и багаж", "здания отелей, кровати, транспорт"],
  },
  time: {
    en: ["clocks, watches, timers and the hourglass", "calendars, schedules, tickets"],
    ru: ["часы, таймеры и песочные часы", "календари, расписания, билеты"],
  },
  "sky & weather": {
    en: [
      "sun, moon, stars, planets, clouds, rain, snow, rainbow, umbrella, fire, water drops, waves",
      "landscapes, buildings, vehicles, Christmas decorations",
    ],
    ru: [
      "солнце, луна, звёзды, планеты, облака, дождь, снег, радуга, зонт, огонь, капли воды, волны",
      "ландшафты, здания, транспорт, новогодние украшения",
    ],
  },
  event: {
    en: [
      "celebrations, gifts, balloons, fireworks, tickets, holiday decorations and festive items",
      "sports and game prizes, music, tableware, cakes",
    ],
    ru: [
      "праздники, подарки, шарики, фейерверки, билеты, праздничные украшения и атрибуты",
      "спортивные призы, музыка, посуда, торты",
    ],
  },
  "award-medal": {
    en: ["trophies, medals and prizes", "tickets, party items, sports equipment"],
    ru: ["кубки, медали и призы", "билеты, праздничные атрибуты, спортивный инвентарь"],
  },
  sport: {
    en: [
      "sports balls and equipment, fitness, fishing, skiing, skating, martial arts, diving, golf",
      "video games, board games, prizes, sports venues",
    ],
    ru: [
      "спортивные мячи и инвентарь, фитнес, рыбалка, лыжи, коньки, единоборства, дайвинг, гольф",
      "видеоигры, настольные игры, призы, спортивные сооружения",
    ],
  },
  game: {
    en: [
      "video games, board games, cards, puzzles, toys, darts, billiards, kites, magic",
      "sports equipment, prizes, party items, musical instruments",
    ],
    ru: [
      "видеоигры, настольные игры, карты, пазлы, игрушки, дартс, бильярд, воздушные змеи, магия",
      "спортивный инвентарь, призы, праздничные атрибуты, музыкальные инструменты",
    ],
  },
  "arts & crafts": {
    en: ["painting, theatre, sewing and knitting supplies", "writing tools, books, musical instruments, clothing"],
    ru: [
      "живопись, театр, принадлежности для шитья и вязания",
      "письменные принадлежности, книги, музыкальные инструменты, одежда",
    ],
  },
  clothing: {
    en: [
      "clothes, shoes, hats, bags, glasses, jewelry, lipstick, crown, ring, gem stone",
      "sports equipment, tools, household items, toys",
    ],
    ru: [
      "одежда, обувь, шапки, сумки, очки, украшения, помада, корона, кольцо, драгоценный камень",
      "спортивный инвентарь, инструменты, предметы быта, игрушки",
    ],
  },
  sound: {
    en: ["speakers, bells, megaphones and alarms", "headphones, microphones, instruments, phones"],
    ru: ["колонки, колокольчики, мегафоны и сигналы", "наушники, микрофоны, инструменты, телефоны"],
  },
  music: {
    en: [
      "music notes, microphones, headphones, radio and studio equipment",
      "musical instruments, speakers, concerts and tickets",
    ],
    ru: [
      "ноты, микрофоны, наушники, радио и студийное оборудование",
      "музыкальные инструменты, колонки, концерты и билеты",
    ],
  },
  "musical-instrument": {
    en: ["musical instruments", "music notes, headphones, microphones, speakers"],
    ru: ["музыкальные инструменты", "ноты, наушники, микрофоны, колонки"],
  },
  phone: {
    en: ["mobile phones, landlines and pagers", "computers, cameras, headphones"],
    ru: ["мобильные телефоны, стационарные телефоны и пейджеры", "компьютеры, камеры, наушники"],
  },
  computer: {
    en: [
      "laptops, desktops, printers, keyboards, mice, storage media, batteries, plugs, the abacus",
      "phones, cameras, TVs, game consoles, office supplies",
    ],
    ru: [
      "ноутбуки, компьютеры, принтеры, клавиатуры, мыши, носители данных, батарейки, вилки, счёты",
      "телефоны, камеры, телевизоры, игровые консоли, канцелярия",
    ],
  },
  "light & video": {
    en: [
      "cameras, film, video, TV, light bulbs, candles, lamps and lanterns",
      "phones, computers, music equipment, fire and weather",
    ],
    ru: [
      "фотоаппараты, кино, видео, телевизоры, лампочки, свечи, лампы и фонари",
      "телефоны, компьютеры, музыкальное оборудование, огонь и погода",
    ],
  },
  "book-paper": {
    en: [
      "books, notebooks, newspapers, bookmarks, scrolls, labels and paper",
      "writing tools, mail, office supplies, money",
    ],
    ru: [
      "книги, блокноты, газеты, закладки, свитки, ярлыки и бумага",
      "письменные принадлежности, почта, канцелярия, деньги",
    ],
  },
  money: {
    en: [
      "cash, coins, credit cards, receipts and money bags",
      "gem stones and jewelry, gift boxes, bank buildings, office supplies",
    ],
    ru: [
      "наличные, монеты, кредитные карты, чеки и мешки денег",
      "драгоценные камни и украшения, подарочные коробки, здания банков, канцелярия",
    ],
  },
  mail: {
    en: [
      "envelopes, packages, mailboxes, postboxes and ballot boxes",
      "love letters, books, paper documents, gift boxes",
    ],
    ru: [
      "конверты, посылки, почтовые ящики и урны для голосования",
      "любовные письма, книги, бумажные документы, подарочные коробки",
    ],
  },
  writing: {
    en: ["pens, pencils, brushes, crayons and notes", "books, paper, office supplies, art supplies for painting"],
    ru: ["ручки, карандаши, кисти, мелки и заметки", "книги, бумага, канцелярия, принадлежности для живописи"],
  },
  office: {
    en: [
      "briefcases, folders, calendars, clipboards, paper clips, scissors, rulers and charts",
      "books, writing tools, computers, money",
    ],
    ru: [
      "портфели, папки, календари, планшеты, скрепки, ножницы, линейки и диаграммы",
      "книги, письменные принадлежности, компьютеры, деньги",
    ],
  },
  lock: {
    en: ["locks and keys", "tools, security guards, computers"],
    ru: ["замки и ключи", "инструменты, охрана, компьютеры"],
  },
  tool: {
    en: [
      "hand and power tools, hardware, weapons (dagger, swords, bow, bomb), shields, magnets, ladders, chains, scales",
      "household items, medical items, science equipment, sports equipment",
    ],
    ru: [
      "ручные и электрические инструменты, крепёж, оружие (кинжал, мечи, лук, бомба), щиты, магниты, лестницы, цепи, весы",
      "предметы быта, медицинские предметы, научное оборудование, спортивный инвентарь",
    ],
  },
  science: {
    en: [
      "laboratory equipment, telescopes, microscopes, DNA and atoms",
      "medical items, tools, computers, space vehicles",
    ],
    ru: [
      "лабораторное оборудование, телескопы, микроскопы, ДНК и атомы",
      "медицинские предметы, инструменты, компьютеры, космический транспорт",
    ],
  },
  medical: {
    en: ["medicine and first aid", "science equipment, body parts, household items"],
    ru: ["лекарства и первая помощь", "научное оборудование, части тела, предметы быта"],
  },
  household: {
    en: [
      "furniture, doors, windows, bathroom, cleaning, kitchen supplies and personal care items",
      "tableware, clothing, tools, electronics, toys",
    ],
    ru: [
      "мебель, двери, окна, ванная, уборка, кухонные принадлежности и средства личной гигиены",
      "посуда, одежда, инструменты, электроника, игрушки",
    ],
  },
  "other-object": {
    en: [
      "cigarettes, amulets, statues, memorial objects, placards and ID cards",
      "tools, household items, jewelry, religious buildings",
    ],
    ru: [
      "сигареты, амулеты, статуи, мемориальные предметы, таблички и удостоверения",
      "инструменты, предметы быта, украшения, религиозные здания",
    ],
  },
  "transport-sign": {
    en: ["public signs such as ATM and passport control: travel paperwork", "vehicles"],
    ru: ["общественные знаки вроде банкомата и паспортного контроля: документы для поездки", "транспорт"],
    examples: ["🏧"],
  },
  warning: {
    en: ["warning and prohibition signs: 18+ gifts, quitting smoking", "weapons"],
    ru: ["предупреждающие и запрещающие знаки: подарки 18+, отказ от курения", "оружие"],
    examples: ["⚠️"],
  },
  arrow: {
    en: ["arrows: directions, coming soon, top choice", "compasses, bow and arrow"],
    ru: ["стрелки: направление, «скоро», лучший выбор", "компасы, лук и стрелы"],
    examples: ["➡️"],
  },
  religion: {
    en: ["religious symbols: religious holidays, peace", "places of worship"],
    ru: ["религиозные символы: религиозные праздники, мир", "храмы"],
    examples: ["✝️"],
  },
  zodiac: {
    en: ["zodiac signs: astrology gifts, horoscopes", "stars and planets"],
    ru: ["знаки зодиака: астрологические подарки, гороскопы", "звёзды и планеты"],
    examples: ["♈"],
  },
  "av-symbol": {
    en: ["media buttons such as play, cinema and Wi-Fi: streaming, mobile plans", "devices"],
    ru: ["кнопки медиа вроде воспроизведения, кино и Wi-Fi: стриминг, мобильная связь", "устройства"],
    examples: ["▶️"],
  },
  gender: {
    en: ["female, male and transgender signs: Women's Day as a symbol", "flowers, people"],
    ru: ["женский, мужской и трансгендерный знаки: символ 8 Марта", "цветы, люди"],
    examples: ["♀️"],
  },
  math: {
    en: ["math signs and infinity: math tutoring, forever", "school supplies"],
    ru: ["математические знаки и бесконечность: репетитор по математике, «навсегда»", "школьные принадлежности"],
    examples: ["➕"],
  },
  punctuation: {
    en: ["exclamation and question marks: a mystery box, quizzes", "books"],
    ru: ["восклицательные и вопросительные знаки: коробка-загадка, квизы", "книги"],
    examples: ["❓"],
  },
  currency: {
    en: ["currency exchange and the dollar sign: money as a theme", "cash, cards"],
    ru: ["обмен валюты и знак доллара: деньги как тема", "наличные, карты"],
  },
  "other-symbol": {
    en: ["check marks, recycling, trademark and other signs: eco gifts, a to-do list", "medicine"],
    ru: ["галочки, переработка, торговая марка и другие знаки: эко-подарки, список дел", "лекарства"],
    examples: ["♻️"],
  },
  keycap: {
    en: ["keycap digits 0 to 10: an age, a number as a theme", "dates"],
    ru: ["клавиши с цифрами от 0 до 10: возраст, число как тема", "даты"],
    examples: ["1️⃣"],
  },
  alphanum: {
    en: ["letter buttons such as ABC, FREE, NEW, SOS and blood types: a free gift, blood donation", "alphabet toys"],
    ru: ["кнопки с буквами вроде ABC, FREE, NEW, SOS и групп крови: бесплатный подарок, донорство", "игрушки с алфавитом"],
    examples: ["🆓"],
  },
  geometric: {
    en: ["colored circles, squares and diamonds: a favorite color", "gems"],
    ru: ["цветные круги, квадраты и ромбы: любимый цвет", "драгоценные камни"],
    examples: ["🔴"],
  },
  flag: {
    en: ["chequered, rainbow, pirate and other flags: motorsport, pride, pirates", "country flags"],
    ru: ["клетчатый, радужный, пиратский и другие флаги: автоспорт, прайд, пираты", "флаги стран"],
    examples: ["🏁", "🏳️‍🌈", "🏴‍☠️"],
  },
  "country-flag-a-l": {
    en: ["flags of countries named A to L in English: trips and travel there, souvenirs or a language from that country", "countries named M to Z"],
    ru: ["флаги стран на A–L по-английски: поездки и путешествия туда, сувениры или язык этой страны", "страны на M–Z"],
    examples: ["🇨🇳", "🇩🇪", "🇬🇪", "🇮🇹"],
    namesOnly: true,
  },
  "country-flag-m-z": {
    en: ["flags of countries named M to Z in English: trips and travel there, souvenirs or a language from that country", "countries named A to L"],
    ru: ["флаги стран на M–Z по-английски: поездки и путешествия туда, сувениры или язык этой страны", "страны на A–L"],
    examples: ["🇷🇺", "🇹🇷", "🇦🇪", "🇺🇸"],
    namesOnly: true,
  },
  "subdivision-flag": {
    en: ["flags of England, Scotland and Wales: a trip there", "the United Kingdom flag"],
    ru: ["флаги Англии, Шотландии и Уэльса: поездка туда", "флаг Великобритании"],
    namesOnly: true,
  },
};

const noteText = (parts: Triplet, labels: Triplet) =>
  `${labels[0]} ${parts[0]}; ${labels[1]} ${parts[1]}; ${labels[2]} ${parts[2]}`;

/** The icons a note lists as examples: all of them, or its `examples` (compared without FE0F), which must exist. */
export function exampleIcons(subgroup: string, icons: CatalogIcon[]): CatalogIcon[] {
  const listed = SUBGROUP_NOTES[subgroup]?.examples;
  if (listed === undefined) return icons;
  const bare = (emoji: string) => emoji.replace(FE0F, "");
  const wanted = new Set(listed.map(bare));
  const shown = icons.filter((icon) => wanted.has(bare(icon.emoji)));
  if (shown.length !== wanted.size) throw new Error(`examples of subgroup "${subgroup}" are not all in it`);
  return shown;
}

/** One line, uniform: "Includes: …; excludes: …; examples: … | Включает: …; не включает: …; примеры: …". */
export function describeSubgroup(subgroup: string, icons: CatalogIcon[]): string {
  const note = SUBGROUP_NOTES[subgroup];
  if (!note) throw new Error(`no description for subgroup "${subgroup}"; add it to SUBGROUP_NOTES`);
  const shown = exampleIcons(subgroup, icons);
  const name = (tts: string) => (note.namesOnly && tts.includes(": ") ? tts.slice(tts.indexOf(": ") + 2) : tts);
  const en: Triplet = [note.en[0], note.en[1], shown.map((icon) => name(icon.en.tts)).join(", ")];
  const ru: Triplet = [note.ru[0], note.ru[1], shown.map((icon) => name(icon.ru.tts)).join(", ")];
  return `${noteText(en, ["Includes:", "excludes:", "examples:"])} | ${noteText(ru, ["Включает:", "не включает:", "примеры:"])}`;
}

// ---------- building ----------

/** SHA-256 with the platform Web Crypto implementation (Node and Worker test runtime). */
export async function sha256(text: string): Promise<string> {
  const bytes = new TextEncoder().encode(text);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** First 12 hex digits of the SHA-256 of the catalog content (icons and subgroup descriptions), `cldr-` prefixed. */
export async function catalogVersion(
  icons: Record<string, CatalogIcon>,
  subgroups: Record<string, CatalogSubgroup>,
): Promise<string> {
  return `cldr-${(await sha256(JSON.stringify({ icons, subgroups }))).slice(0, 12)}`;
}

/** The catalog, deterministic in its inputs. Includes `none` (🎁) first, outside every subgroup. */
export async function buildCatalog(sources: Sources): Promise<Catalog> {
  const icons: Record<string, CatalogIcon> = {
    [GENERIC_KEY]: {
      emoji: GENERIC_EMOJI,
      group: "",
      subgroup: "",
      en: { tts: "generic gift", keywords: ["gift", "present", "unclear", "none of the others"] },
      ru: { tts: "подарок", keywords: ["подарок", "неясно", "ничего из остального"] },
    },
  };
  const subgroups: Record<string, CatalogSubgroup> = {};
  for (const entry of parseEmojiTest(sources.emojiTest)) {
    if (!isEligible(entry)) continue;
    const key = iconKey(entry.codepoints);
    if (icons[key]) throw new Error(`duplicate icon key ${key}`);
    const en = localized(sources.en, entry.emoji, "English");
    const subgroup = catalogSubgroup(entry.subgroup, en);
    icons[key] = {
      emoji: entry.emoji,
      group: entry.group,
      subgroup,
      en,
      ru: localized(sources.ru, entry.emoji, "Russian"),
    };
    const id = subgroupKey(subgroup);
    (subgroups[id] ??= {
      group: entry.group,
      subgroup,
      keys: [],
      description: "",
    }).keys.push(key);
  }
  for (const subgroup of Object.values(subgroups))
    subgroup.description = describeSubgroup(
      subgroup.subgroup,
      subgroup.keys.map((key) => icons[key]),
    );
  const unused = Object.keys(SUBGROUP_NOTES).filter((name) => !subgroups[subgroupKey(name)]);
  if (unused.length) throw new Error(`SUBGROUP_NOTES has entries for no subgroup: ${unused.join(", ")}`);
  for (const [id, subgroup] of Object.entries(subgroups)) {
    if (subgroup.keys.length + 1 > MAX_CHOICE_OPTIONS)
      throw new Error(`subgroup ${id} has too many icons for one Choice question`);
  }
  if (Object.keys(subgroups).length + 1 > MAX_CHOICE_OPTIONS)
    throw new Error("too many subgroups for one Choice question");
  return { version: await catalogVersion(icons, subgroups), icons, subgroups };
}

// ---------- rendering ----------

/** JSON with the variation selector escaped, so the invisible FE0F survives editors and reviews. */
const literal = (value: unknown) => JSON.stringify(value).replace(/️/g, "\\uFE0F");

const MODULE_TEMPLATE_HEAD = `// Generated by scripts/build-cldr-catalog.ts from eval/data/{emoji-test.txt,cldr-*.json}. Do not edit
// by hand: run \`node --experimental-strip-types scripts/build-cldr-catalog.ts\` in icon-worker/ (add --check to verify).
//
// Every emoji that can depict a gift or its theme (no Component group, skin-tone or hair-style variants, and no gendered
// duplicates of a gender-neutral person) with Unicode group/subgroup and CLDR English and Russian names.
// Stage 1 of the two-stage picker chooses a subgroup, stage 2 an emoji inside it; both options lists stay within
// Jev's 255-option limit. \`CATALOG_VERSION\` is a hash of the content, so cached answers never outlive a change.

export interface CatalogName {
  tts: string;
  keywords: string[];
}

export interface CatalogIcon {
  /** Fully-qualified emoji, variation selectors kept. */
  emoji: string;
  group: string;
  subgroup: string;
  en: CatalogName;
  ru: CatalogName;
}

export interface CatalogSubgroup {
  group: string;
  subgroup: string;
  keys: string[];
  description: string;
}

/** The option meaning "no icon here depicts the gift"; its emoji is 🎁 for compatibility with the flat catalog. */
export const GENERIC_KEY = ${literal(GENERIC_KEY)};
`;

const MODULE_TEMPLATE_TAIL = `
/** "wrapped gift: birthday, bow, … | подарок: день рождения, …"; \`maxKeywords\` trims each language's list. */
export function describeIcon(icon: CatalogIcon, maxKeywords = Infinity): string {
  const part = (name: CatalogName) => [name.tts, ...name.keywords.slice(0, maxKeywords)].filter((word, i, all) => all.indexOf(word) === i);
  const [en, ru] = [part(icon.en), part(icon.ru)];
  return \`\${en[0]}\${en.length > 1 ? \`: \${en.slice(1).join(", ")}\` : ""} | \${ru[0]}\${ru.length > 1 ? \`: \${ru.slice(1).join(", ")}\` : ""}\`;
}


`;

/** The full text of src/cldr-catalog.ts. */
export function renderModule(catalog: Catalog): string {
  const lines = [MODULE_TEMPLATE_HEAD];
  lines.push(`export const CATALOG_VERSION = ${literal(catalog.version)};`, "");
  lines.push("export const ICONS: Record<string, CatalogIcon> = {");
  for (const [key, icon] of Object.entries(catalog.icons)) lines.push(`  ${key}: ${literal(icon)},`);
  lines.push(
    "};",
    "",
    "/** Unicode subgroups (key = lowercase slug), each with its icons and the stage-1 description. */",
  );
  lines.push("export const SUBGROUPS: Record<string, CatalogSubgroup> = {");
  for (const [id, subgroup] of Object.entries(catalog.subgroups)) lines.push(`  ${id}: ${literal(subgroup)},`);
  lines.push("};");
  return lines.join("\n") + "\n" + MODULE_TEMPLATE_TAIL;
}

/** Everything from the raw source files to the module text. */
export async function generateModule(sources: Sources): Promise<string> {
  return renderModule(await buildCatalog(sources));
}

/** One language's CLDR annotations: the base file's entries over the derived file's (flags and keycaps). */
export function mergeAnnotations(
  base: { annotations: { annotations: Annotations } },
  derived: { annotationsDerived: { annotations: Annotations } },
): Annotations {
  return { ...derived.annotationsDerived.annotations, ...base.annotations.annotations };
}

// ---------- command line ----------

async function main() {
  // Node-only imports stay inside main so the pure part above also loads in the Worker test runtime.
  // @ts-ignore -- icon-worker has no Node type definitions
  const { readFileSync, writeFileSync } = await import("node:fs");
  const data = (name: string) => new URL(`../eval/data/${name}`, import.meta.url);
  const json = (name: string) => JSON.parse(readFileSync(data(name), "utf8"));
  const output = await generateModule({
    emojiTest: readFileSync(data("emoji-test.txt"), "utf8"),
    en: mergeAnnotations(json("cldr-en.json"), json("cldr-derived-en.json")),
    ru: mergeAnnotations(json("cldr-ru.json"), json("cldr-derived-ru.json")),
  });
  const target = new URL("../src/cldr-catalog.ts", import.meta.url);
  // @ts-ignore -- no Node type definitions
  const check = (globalThis.process?.argv ?? []).includes("--check");
  if (check) {
    if (readFileSync(target, "utf8") !== output) {
      console.error("src/cldr-catalog.ts is stale; run: node --experimental-strip-types scripts/build-cldr-catalog.ts");
      // @ts-ignore -- no Node type definitions
      globalThis.process.exit(1);
    }
    console.log("src/cldr-catalog.ts is up to date");
    return;
  }
  writeFileSync(target, output);
  console.log(`wrote src/cldr-catalog.ts (${output.length} characters)`);
}

if ((import.meta as { main?: boolean }).main) await main();
