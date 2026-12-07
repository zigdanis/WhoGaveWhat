import { GENERIC_KEY, ICONS, SUBGROUPS } from "./cldr-catalog.ts";
import { groupCriteria, emojiCriteria } from "./catalog.ts";
import { bucketFromKey, medianBucket, priceCriteria, priceInstructions, type Currency } from "./prices.ts";

/** Bump when routing, instructions, criteria formatting, confidence semantics or the alternatives change. */
export const PICKER_VERSION = "jev-two-stage-v4";

/** How many ranked icons an answer lists at most. */
export const MAX_ALTERNATIVES = 5;
/** Stage two also asks the runner-up subgroup when stage one gives it at least this probability. */
export const SECOND_GROUP_MIN_PROBABILITY = 0.05;
/** An alternative needs at least this probability: p(subgroup) × p(emoji | subgroup). */
export const MIN_ALTERNATIVE_PROBABILITY = 0.02;
/** A composite icon has at most this many emoji. */
export const MAX_PARTS = 3;
/** With a composite, stage two asks other subgroups that stage one gives at least this probability. */
export const PART_GROUP_MIN_PROBABILITY = 0.01;
/** A composite's other emoji needs at least this probability within its own subgroup's question. */
export const MIN_PART_PROBABILITY = 0.15;
/** Stage two asks at most this many questions in its one request. */
export const MAX_STAGE_TWO_QUESTIONS = 4;
/**
 * Halves of a Unicode subgroup split for size. Stage one cannot reliably tell which half a country falls in, so stage
 * two asks both halves and treats them as one subgroup.
 */
export const SPLIT_SIBLINGS: Readonly<Record<string, string>> = {
  country_flag_a_l: "country_flag_m_z",
  country_flag_m_z: "country_flag_a_l",
};

export const JEV_URL = "https://api.typesafe.ai/v1/systemone";

const INSTRUCTIONS =
  "The state is the name of a present someone gave or received, written by the user " +
  "in any language (often Russian), possibly with typos or brand names. " +
  "Choose the closest recognizable emoji representation of the gift item or experience. " +
  "Use a literal depiction when available; otherwise use its function, what it produces, or a related object or activity. " +
  "The exact object does not need its own emoji: appliances can be represented by the food or drink they make, " +
  "services by the activity, branded products by their product type, and a gift certificate by what it buys. " +
  "Prefer the gift contents over generic packaging. Among similar variants prefer a common general depiction. " +
  "Use none only for an unknown, vague or abstract gift without a meaningful visual association.";

const PARTS_INSTRUCTIONS =
  "The state is the name of a present someone gave or received, written by the user in any language (often Russian). " +
  "How many emoji are needed to show this gift clearly? Answer 1 when one emoji shows it well, including objects whose " +
  "material, brand, size or color does not need its own picture. Answer 2 when the gift combines an item with a theme, " +
  "activity, place, character or contents that one emoji cannot show together (a snowboard jacket is snowboarding plus " +
  "a jacket; a mug with a cat is a cat plus a mug; a trip to Japan is Japan plus travel). Answer 3 only for a set or " +
  "bundle of three clearly different things.";

const PARTS_CRITERIA: Record<string, string> = {
  "1": "one emoji is enough",
  "2": "two emoji: an item plus its theme, activity, place or contents",
  "3": "three emoji: a set of three different things",
};

export interface JevAnswer {
  key: string;
  confidence: number;
  inputTokens: number;
  model: string;
  /**
   * Icon keys (never `none` or the wrapped gift 🎁) ranked by p(subgroup) × p(emoji | subgroup) over every stage-two
   * question, at most MAX_ALTERNATIVES of them at MIN_ALTERNATIVE_PROBABILITY or more. Without probabilities a
   * stage's own choice and confidence stand in for its distribution. Empty after `none` at stage one.
   */
  alternatives: string[];
  /**
   * Icon keys of a composite icon, the other parts first and `key` last, when stage one says the gift needs two or
   * three emoji and the other subgroups give clear parts; empty otherwise.
   */
  composite: string[];
  /**
   * Only when a currency was asked for; null when the price answer is missing or invalid. `source` says
   * whether it came from the whole distribution or only from the top choice.
   */
  price?: { bucket: number; confidence: number; source: "distribution" | "choice" } | null;
}

/** The answer plus earlier failed attempts that may still have been billed (usage unknown). */
export interface JevOutcome {
  answer: JevAnswer;
  unknownUsageAttempts: number;
}

export class JevError extends Error {
  readonly status?: number;
  /** Attempts that may have been billed although no usage was reported. */
  unknownUsageAttempts = 0;
  /** Valid usage already reported by earlier stages. */
  inputTokens = 0;

  constructor(message: string, status?: number) {
    super(message);
    this.status = status;
  }
}

export interface JevOptions {
  apiKey: string;
  model: string;

  /** Adds the price question in this currency. */
  currency?: Currency;
  attemptTimeoutMs: number;
  maxAttempts: number;
  /** Shared deadline keeps both stages and retries within the iOS client's eight seconds. */
  totalTimeoutMs?: number;
  fetcher?: typeof fetch;
  sleep?: (ms: number) => Promise<void>;
}

/** The stage-two question for the subgroup at `index`: `icon`, then `icon2`, `icon3`, … */
export const iconQuestion = (index: number) => (index === 0 ? "icon" : `icon${index + 1}`);

/**
 * Stage one (no `subgroups`): the subgroup question and the parts question, plus the price question with a currency.
 * Stage two: one emoji question per subgroup (`icon`, `icon2`, …); Jev answers questions in parallel, so each extra one
 * adds tokens but no round trip.
 */
export function jevRequestBody(name: string, model: string, currency?: Currency, subgroups: string[] = []) {
  return {
    state: name,
    model,
    questions:
      subgroups.length === 0
        ? {
            group: {
              type: "choice",
              instructions:
                INSTRUCTIONS +
                " Choose the subgroup containing that closest recognizable representation, even when the gift itself is not a literal member of the subgroup.",
              criteria: groupCriteria(),
            },
            parts: { type: "choice", instructions: PARTS_INSTRUCTIONS, criteria: PARTS_CRITERIA },
            ...(currency && {
              price: { type: "choice", instructions: priceInstructions(currency), criteria: priceCriteria(currency) },
            }),
          }
        : Object.fromEntries(
            subgroups.map((subgroup, index) => [
              iconQuestion(index),
              { type: "choice", instructions: INSTRUCTIONS, criteria: emojiCriteria(subgroup) },
            ]),
          ),
  };
}

/**
 * Two sequential choices; stage two gets the selected subgroup (with its other half when it was split), plus the
 * runner-up subgroup when stage one gives it enough probability, or the next subgroups when the gift needs a composite.
 * The primary answer is the selected subgroup's top emoji.
 */
export async function chooseIcon(name: string, options: JevOptions): Promise<JevOutcome> {
  let inputTokens = 0;
  let unknownUsageAttempts = 0;
  const deadline = AbortSignal.timeout(options.totalTimeoutMs ?? 7_000);
  const ask = async (subgroups: string[] = []) => {
    const outcome = await requestStage(name, options, deadline, subgroups);
    inputTokens += outcome.answer.inputTokens;
    unknownUsageAttempts += outcome.unknownUsageAttempts;
    return outcome.answer;
  };
  try {
    const first = await ask();
    const { key, confidence, model, price } = first;
    if (key === GENERIC_KEY) {
      return {
        answer: {
          key,
          confidence,
          model,
          inputTokens,
          alternatives: [],
          composite: [],
          ...(options.currency && { price }),
        },
        unknownUsageAttempts,
      };
    }
    const parts = first.parts ?? 1;
    const subgroups = stageTwoSubgroups(first, parts);
    const second = await ask(subgroups);
    const answers = [second, ...(second.others ?? [])].flatMap((answer, index) =>
      answer ? [{ ...answer, subgroup: subgroups[index] }] : [],
    );
    const primary = primaryAnswer(answers, first.key);
    return {
      answer: {
        key: primary.key,
        // Both halves of a split subgroup count toward stage one's confidence.
        confidence: Math.min(
          SPLIT_SIBLINGS[first.key] ? Math.max(first.confidence, groupProbability(first, first.key, true)) : first.confidence,
          primary.confidence,
        ),
        model: second.model,
        inputTokens,
        alternatives: rankAlternatives(first, answers, primary),
        composite: composeIcon(primary, answers, parts),
        ...(options.currency && { price: price ?? null }),
      },
      unknownUsageAttempts,
    };
  } catch (error) {
    const failure = error instanceof JevError ? error : new JevError("invalid answer");
    failure.inputTokens += inputTokens;
    failure.unknownUsageAttempts += unknownUsageAttempts;
    throw failure;
  }
}

/** Retry each stage independently, never repeating a successful first stage. */
async function requestStage(
  name: string,
  options: JevOptions,
  deadline: AbortSignal,
  subgroups: string[],
): Promise<{ answer: StageAnswer; unknownUsageAttempts: number }> {
  const fetcher = options.fetcher ?? fetch;
  const sleep = options.sleep ?? ((ms: number) => new Promise((resolve) => setTimeout(resolve, ms)));
  const currency = subgroups.length === 0 ? options.currency : undefined;
  const body = JSON.stringify(jevRequestBody(name, options.model, currency, subgroups));
  let lastError = new JevError("no attempt made");
  let unknownUsageAttempts = 0;
  let inputTokens = 0;
  for (let attempt = 1; attempt <= options.maxAttempts; attempt++) {
    if (deadline.aborted) {
      lastError = new JevError("timeout");
      break;
    }
    if (attempt > 1) await backoff(200 * attempt + Math.floor(Math.random() * 200), sleep, deadline);
    if (deadline.aborted) {
      lastError = new JevError("timeout");
      break;
    }
    let response: Response;
    let json: unknown;
    try {
      response = await fetcher(JEV_URL, {
        method: "POST",
        headers: { Authorization: `Bearer ${options.apiKey}`, "Content-Type": "application/json" },
        body,
        signal: AbortSignal.any([deadline, AbortSignal.timeout(options.attemptTimeoutMs)]),
      });
      if (!response.ok) {
        await response.body?.cancel();
        lastError = new JevError(`status ${response.status}`, response.status);
        if (response.status >= 500 && response.status !== 529) unknownUsageAttempts += 1;
        if (!isRetryable(response.status)) break;
        continue;
      }
      json = await response.json();
    } catch (error) {
      unknownUsageAttempts += 1;
      if (error instanceof SyntaxError) {
        lastError = new JevError("malformed reply");
        break;
      }
      lastError = new JevError(error instanceof Error && error.name === "TimeoutError" ? "timeout" : "network");
      continue;
    }
    try {
      // A malformed choice can still carry valid billable usage.
      inputTokens = parseUsage(json);
      return {
        answer: parseAnswer(json, subgroups, currency),
        unknownUsageAttempts,
      };
    } catch (error) {
      if (!hasUsage(json)) unknownUsageAttempts += 1;
      lastError = error instanceof JevError ? error : new JevError("invalid answer");
      break;
    }
  }
  lastError.inputTokens = inputTokens;
  lastError.unknownUsageAttempts = unknownUsageAttempts;
  throw lastError;
}

/** Backoff also stops at the shared deadline; remove the listener when the delay wins. */
async function backoff(ms: number, sleep: (ms: number) => Promise<void>, deadline: AbortSignal): Promise<void> {
  let onAbort: () => void = () => {};
  const aborted = new Promise<void>((resolve) => {
    onAbort = resolve;
  });
  deadline.addEventListener("abort", onAbort, { once: true });
  try {
    if (!deadline.aborted) await Promise.race([sleep(ms), aborted]);
  } finally {
    deadline.removeEventListener("abort", onAbort);
  }
}

function hasUsage(json: unknown): boolean {
  try {
    parseUsage(json);
    return true;
  } catch {
    return false;
  }
}

function parseUsage(json: unknown): number {
  const tokens = (json as { usage?: { input_tokens?: unknown } } | null)?.usage?.input_tokens;
  if (typeof tokens !== "number" || !Number.isSafeInteger(tokens) || tokens < 0) throw new JevError("bad usage");
  return tokens;
}

function isRetryable(status: number): boolean {
  return status === 429 || status === 529 || status >= 500;
}

/** One question's validated choice, its confidence and, when usable, its probability per option. */
export interface ChoiceAnswer {
  key: string;
  confidence: number;
  probabilities: Record<string, number> | null;
}

/** One stage's reply: the main choice (`group` or `icon`), and in stage two the other subgroups' answers. */
export interface StageAnswer extends ChoiceAnswer {
  inputTokens: number;
  model: string;
  price?: JevAnswer["price"];
  /** Stage one: how many emoji the gift needs, 1 when the parts answer is missing or invalid. */
  parts?: number;
  /** Stage two: the answers for the other subgroups asked, in order; null for one that came back unusable. */
  others?: (ChoiceAnswer | null)[];
}

/**
 * Validates Jev's reply instead of trusting it: the choice must be one of our keys. A bad price or parts answer only
 * drops that answer, and a bad answer for another subgroup only drops that subgroup; the icon is still usable.
 * The price is read from the whole distribution (`medianBucket`) when Jev sends one. No `subgroups` means stage one.
 */
export function parseAnswer(json: unknown, subgroups: string[] = [], currency?: Currency): StageAnswer {
  const root = json as {
    model?: unknown;
    answers?: Record<string, { choice?: unknown; confidence?: unknown; probabilities?: unknown } | undefined>;
    usage?: { input_tokens?: unknown };
  } | null;
  const inputTokens = parseUsage(json);
  const stageOne = subgroups.length === 0;
  const parsed = parseChoice(
    stageOne ? root?.answers?.group : root?.answers?.icon,
    stageOne ? groupCriteria() : emojiCriteria(subgroups[0]),
  );
  // An unusable half of a split subgroup counts as `none` when its other half, asked next, found a real icon;
  // otherwise the stage fails, so the next request asks again instead of a cached answer without an icon.
  const half =
    !stageOne && subgroups[1] !== undefined && subgroups[1] === SPLIT_SIBLINGS[subgroups[0]]
      ? parseChoice(root?.answers?.icon2, emojiCriteria(subgroups[1]))
      : null;
  const halfAnswered = half !== null && isIcon(half.key);
  const main = parsed ?? (halfAnswered ? { key: GENERIC_KEY, confidence: 0, probabilities: null } : null);
  if (main === null) throw new JevError("unknown choice");
  const result: StageAnswer = { ...main, inputTokens, model: typeof root?.model === "string" ? root.model : "unknown" };
  if (stageOne) result.parts = partsCount(parseChoice(root?.answers?.parts, PARTS_CRITERIA));
  else {
    result.others = subgroups
      .slice(1)
      .map((subgroup, index) => parseChoice(root?.answers?.[iconQuestion(index + 1)], emojiCriteria(subgroup)));
  }
  if (currency === undefined) return result;
  const price = root?.answers?.price;
  const median = medianBucket(currency, price?.probabilities);
  if (median !== null) return { ...result, price: { ...median, source: "distribution" } };
  // Without a usable distribution, fall back to the single choice and Jev's confidence in it.
  const bucket = bucketFromKey(currency, price?.choice);
  const priceConfidence = price?.confidence;
  if (bucket === null || typeof priceConfidence !== "number" || !(priceConfidence >= 0 && priceConfidence <= 1)) {
    return { ...result, price: null };
  }
  return { ...result, price: { bucket, confidence: priceConfidence, source: "choice" } };
}

/**
 * 1 unless two and three emoji together are likelier than one; then 2 or 3, whichever is likelier.
 * Without a distribution the choice itself counts.
 */
export function partsCount(answer: ChoiceAnswer | null): number {
  if (answer === null) return 1;
  const p = answer.probabilities;
  if (p === null) return Number(answer.key);
  if ((p["1"] ?? 0) >= (p["2"] ?? 0) + (p["3"] ?? 0)) return 1;
  return (p["3"] ?? 0) > (p["2"] ?? 0) ? 3 : 2;
}

/** A choice among exactly `options`, with a confidence in 0…1; null when either is invalid. */
function parseChoice(
  answer: { choice?: unknown; confidence?: unknown; probabilities?: unknown } | undefined,
  options: Record<string, string>,
): ChoiceAnswer | null {
  const key = answer?.choice;
  const confidence = answer?.confidence;
  if (typeof key !== "string" || !Object.hasOwn(options, key)) return null;
  if (typeof confidence !== "number" || !(confidence >= 0 && confidence <= 1)) return null;
  return { key, confidence, probabilities: parseProbabilities(answer?.probabilities, options) };
}

/**
 * The probability per option asked, or null when the distribution is missing or malformed: not an object, a value
 * for an option that is not a number in 0…1, no option at all, a total of 0, or a total well above 1 (Jev rounds
 * each value).
 * Keys that were not asked are ignored, and options Jev leaves out count as 0.
 */
export function parseProbabilities(raw: unknown, options: Record<string, string>): Record<string, number> | null {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) return null;
  const result: Record<string, number> = {};
  let total = 0;
  for (const key of Object.keys(options)) {
    if (!Object.hasOwn(raw, key)) continue;
    const value = (raw as Record<string, unknown>)[key];
    if (typeof value !== "number" || !(value >= 0 && value <= 1)) return null;
    result[key] = value;
    total += value;
  }
  return total > 0 && total <= 1.1 ? result : null;
}

/** The most probable other subgroup, when stage one gives it at least SECOND_GROUP_MIN_PROBABILITY. */
export function runnerUp(first: ChoiceAnswer, exclude: string[] = [first.key]): string | undefined {
  return otherSubgroups(first, exclude, SECOND_GROUP_MIN_PROBABILITY)[0];
}

/** Subgroups other than `exclude` and none, by stage one's probability, with at least `min` of it. */
function otherSubgroups(first: ChoiceAnswer, exclude: string[], min: number): string[] {
  return Object.entries(first.probabilities ?? {})
    .filter(([key, probability]) => !exclude.includes(key) && key !== GENERIC_KEY && probability >= min)
    .sort((a, b) => b[1] - a[1])
    .map(([key]) => key);
}

/**
 * Stage two's subgroups: the selected one first, its other half when it was split, then the runner-up for a single
 * icon, or the next subgroups (one more than the parts still missing, so a part can be skipped) for a composite,
 * each part's split subgroup with its other half. At most MAX_STAGE_TWO_QUESTIONS.
 */
export function stageTwoSubgroups(first: ChoiceAnswer, parts: number): string[] {
  const withHalf = (key: string) => [key, ...(SPLIT_SIBLINGS[key] ? [SPLIT_SIBLINGS[key]] : [])];
  const subgroups = withHalf(first.key);
  const others =
    parts < 2
      ? [runnerUp(first, subgroups)].filter((key) => key !== undefined)
      : otherSubgroups(first, subgroups, PART_GROUP_MIN_PROBABILITY)
          // Both halves of a split subgroup are one candidate part.
          .filter((key, index, keys) => !keys.slice(0, index).includes(SPLIT_SIBLINGS[key]))
          .slice(0, parts);
  // A split subgroup goes in with both halves or not at all, so the budget never asks only the wrong half.
  for (const key of others) {
    const group = withHalf(key).filter((member) => !subgroups.includes(member));
    if (subgroups.length + group.length <= MAX_STAGE_TWO_QUESTIONS) subgroups.push(...group);
  }
  return subgroups;
}

/** Stage one's probability for `subgroup`, with its other half added for a split one when `merged`. */
function groupProbability(first: ChoiceAnswer, subgroup: string, merged: boolean): number {
  const own = (key: string) => first.probabilities?.[key] ?? (key === first.key ? first.confidence : 0);
  const sibling = SPLIT_SIBLINGS[subgroup];
  return own(subgroup) + (merged && sibling !== undefined ? own(sibling) : 0);
}

/** The app's default icon. It ends every cycle on its own, so a ranked slot for it would be wasted. */
export const GIFT_EMOJI = "🎁";

const isIcon = (key: string) => key !== GENERIC_KEY && ICONS[key]?.emoji !== GIFT_EMOJI;

/** A stage-two answer with the subgroup it was asked for. */
export type SubgroupAnswer = ChoiceAnswer & { subgroup: string };

/**
 * The selected subgroup's answer, or its other half's when that one is a real icon and the selected half's is not or
 * is less confident. `answers[0]` is always the selected subgroup's.
 */
function primaryAnswer(answers: SubgroupAnswer[], selected: string): SubgroupAnswer {
  const [main] = answers;
  const half = answers.find((answer) => answer.subgroup === SPLIT_SIBLINGS[selected]);
  if (half === undefined || !isIcon(half.key)) return main;
  return !isIcon(main.key) || half.confidence > main.confidence ? half : main;
}

/** The answer's options by probability, without none or the gift; its choice and confidence without a distribution. */
function rankedIcons(answer: ChoiceAnswer): [string, number][] {
  return Object.entries(answer.probabilities ?? { [answer.key]: answer.confidence })
    .filter(([key]) => isIcon(key))
    .sort((a, b) => b[1] - a[1]);
}

/**
 * Icon keys from every stage-two question ranked by p(subgroup) × p(emoji | subgroup), without `none` or the wrapped
 * gift (both are 🎁), which are left out before the list is cut to MAX_ALTERNATIVES. The half of a split subgroup that
 * gave the primary icon gets both halves' probability, and the other half is left out: its spread over unrelated flags
 * is noise. A missing distribution falls back to the question's own choice with its confidence (and the
 * selected subgroup to stage one's confidence), so without any probabilities the list is just the primary choice.
 */
export function rankAlternatives(first: ChoiceAnswer, answers: SubgroupAnswer[], primary = answers[0]): string[] {
  const scored = answers.flatMap((answer) => {
    // The primary's other half lent its probability to the primary; its own options are noise around a miss.
    if (answer !== primary && answer.subgroup === SPLIT_SIBLINGS[primary.subgroup]) return [];
    const weight = groupProbability(first, answer.subgroup, answer === primary);
    return rankedIcons(answer).map(([key, probability]) => ({ key, score: weight * probability }));
  });
  // A stable sort keeps the selected subgroup's options ahead on ties.
  return [
    ...new Set(
      scored
        .filter((candidate) => candidate.score >= MIN_ALTERNATIVE_PROBABILITY)
        .sort((a, b) => b.score - a.score)
        .map((candidate) => candidate.key),
    ),
  ].slice(0, MAX_ALTERNATIVES);
}

/**
 * A composite for a gift that needs `parts` emoji: the primary icon plus the top icon of each further subgroup asked
 * (MIN_PART_PROBABILITY or more within its question, a different emoji),
 * subgroups of another Unicode group first (a mug with a cat is a cat and a mug, not a drink and a mug). Both halves
 * of a split subgroup make one part, from the more confident half. Only a set of three may also use the primary
 * subgroup's own runners-up for its last part (a tea, coffee and chocolate set is 🍫🍵☕); for two parts, two guesses for the same item
 * are not a composite. The other parts come first and the primary last, the way "snowboard jacket" reads 🏂🧥. Empty
 * for one part, when the primary is not an icon, or when no second part qualifies.
 */
export function composeIcon(primary: SubgroupAnswer, answers: SubgroupAnswer[], parts: number): string[] {
  if (parts < 2 || !isIcon(primary.key)) return [];
  const limit = Math.min(parts, MAX_PARTS);
  const chosen = [primary.key];
  const emoji = (key: string) => ICONS[key]?.emoji;
  // A further subgroup's `none` is no reason to skip it: its question asks for the whole gift, which is usually not a
  // member (a mug with a cat answers none 74%, 😺 20% in cat faces).
  const candidates = (answer: ChoiceAnswer) =>
    rankedIcons(answer).filter(([, probability]) => probability >= MIN_PART_PROBABILITY);
  const take = (answer: ChoiceAnswer, count: number) => {
    for (const [key] of candidates(answer)) {
      if (chosen.length >= limit || count === 0) break;
      if (chosen.some((other) => emoji(other) === emoji(key))) continue;
      chosen.push(key);
      count -= 1;
    }
  };
  const family = (subgroup: string) => [subgroup, SPLIT_SIBLINGS[subgroup]].filter(Boolean).sort().join("+");
  // One answer per family: the half whose best part is likelier.
  const best = new Map<string, SubgroupAnswer>();
  for (const answer of answers) {
    if (family(answer.subgroup) === family(primary.subgroup)) continue;
    const current = best.get(family(answer.subgroup));
    const score = (a: SubgroupAnswer) => candidates(a)[0]?.[1] ?? 0;
    if (current === undefined || score(answer) > score(current)) best.set(family(answer.subgroup), answer);
  }
  const others = [...best.values()];
  const sameGroup = (answer: SubgroupAnswer) => SUBGROUPS[answer.subgroup]?.group === SUBGROUPS[primary.subgroup]?.group;
  for (const answer of [...others.filter((a) => !sameGroup(a)), ...others.filter(sameGroup)]) take(answer, 1);
  // Only after another subgroup gave a part, so a set is never two guesses for one item.
  if (limit === 3 && chosen.length >= 2) take(primary, MAX_PARTS);
  return chosen.length < 2 ? [] : [...chosen.slice(1), chosen[0]];
}
