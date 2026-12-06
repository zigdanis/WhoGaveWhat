import { GENERIC_KEY, ICONS } from "./cldr-catalog.ts";
import { groupCriteria, emojiCriteria } from "./catalog.ts";
import { bucketFromKey, medianBucket, priceCriteria, priceInstructions, type Currency } from "./prices.ts";

/** Bump when routing, instructions, criteria formatting, confidence semantics or the alternatives change. */
export const PICKER_VERSION = "jev-two-stage-v3";

/** How many ranked icons an answer lists at most. */
export const MAX_ALTERNATIVES = 5;
/** Stage two also asks the runner-up subgroup when stage one gives it at least this probability. */
export const SECOND_GROUP_MIN_PROBABILITY = 0.05;
/** An alternative needs at least this probability: p(subgroup) × p(emoji | subgroup). */
export const MIN_ALTERNATIVE_PROBABILITY = 0.02;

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

export interface JevAnswer {
  key: string;
  confidence: number;
  inputTokens: number;
  model: string;
  /**
   * Icon keys (never `none` or the wrapped gift 🎁) ranked by p(subgroup) × p(emoji | subgroup) over the top subgroup and, when stage one
   * gives it enough probability, the runner-up, at most MAX_ALTERNATIVES of them at MIN_ALTERNATIVE_PROBABILITY or more.
   * Without probabilities a stage's own choice and confidence stand in for its distribution. Empty after `none` at
   * stage one.
   */
  alternatives: string[];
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

/**
 * Stage one (no `subgroup`): the subgroup question, plus the price question with a currency. Stage two: the emoji
 * question for `subgroup` and, with `secondSubgroup`, a second one (`icon2`) for the runner-up subgroup; Jev answers
 * questions in parallel, so the second one adds tokens but no round trip.
 */
export function jevRequestBody(
  name: string,
  model: string,
  currency?: Currency,
  subgroup?: string,
  secondSubgroup?: string,
) {
  return {
    state: name,
    model,
    questions:
      subgroup === undefined
        ? {
            group: {
              type: "choice",
              instructions:
                INSTRUCTIONS +
                " Choose the subgroup containing that closest recognizable representation, even when the gift itself is not a literal member of the subgroup.",
              criteria: groupCriteria(),
            },
            ...(currency && {
              price: { type: "choice", instructions: priceInstructions(currency), criteria: priceCriteria(currency) },
            }),
          }
        : {
            icon: { type: "choice", instructions: INSTRUCTIONS, criteria: emojiCriteria(subgroup) },
            ...(secondSubgroup !== undefined && {
              icon2: { type: "choice", instructions: INSTRUCTIONS, criteria: emojiCriteria(secondSubgroup) },
            }),
          },
  };
}

/**
 * Two sequential choices; stage two gets only the selected subgroup, plus the runner-up subgroup when stage one gives
 * it enough probability. The primary answer is always the selected subgroup's top emoji.
 */
export async function chooseIcon(name: string, options: JevOptions): Promise<JevOutcome> {
  let inputTokens = 0;
  let unknownUsageAttempts = 0;
  const deadline = AbortSignal.timeout(options.totalTimeoutMs ?? 7_000);
  const ask = async (subgroup?: string, secondSubgroup?: string) => {
    const outcome = await requestStage(name, options, deadline, subgroup, secondSubgroup);
    inputTokens += outcome.answer.inputTokens;
    unknownUsageAttempts += outcome.unknownUsageAttempts;
    return outcome.answer;
  };
  try {
    const first = await ask();
    const { key, confidence, model, price } = first;
    if (key === GENERIC_KEY) {
      return {
        answer: { key, confidence, model, inputTokens, alternatives: [], ...(options.currency && { price }) },
        unknownUsageAttempts,
      };
    }
    const second = await ask(key, runnerUp(first));
    return {
      answer: {
        key: second.key,
        confidence: Math.min(first.confidence, second.confidence),
        model: second.model,
        inputTokens,
        alternatives: rankAlternatives(first, second),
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
  subgroup?: string,
  secondSubgroup?: string,
): Promise<{ answer: StageAnswer; unknownUsageAttempts: number }> {
  const fetcher = options.fetcher ?? fetch;
  const sleep = options.sleep ?? ((ms: number) => new Promise((resolve) => setTimeout(resolve, ms)));
  const body = JSON.stringify(
    jevRequestBody(name, options.model, subgroup === undefined ? options.currency : undefined, subgroup, secondSubgroup),
  );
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
        answer: parseAnswer(json, subgroup, subgroup === undefined ? options.currency : undefined, secondSubgroup),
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

/** One stage's reply: the main choice (`group` or `icon`), and in stage two the runner-up subgroup's `icon2`. */
export interface StageAnswer extends ChoiceAnswer {
  inputTokens: number;
  model: string;
  price?: JevAnswer["price"];
  /** The runner-up subgroup's answer, or null when it was not asked or came back unusable. */
  second?: (ChoiceAnswer & { subgroup: string }) | null;
}

/**
 * Validates Jev's reply instead of trusting it: the choice must be one of our keys. A bad
 * price answer only drops the price, and a bad `icon2` answer only drops the runner-up; the icon is still usable.
 * The price is read from the whole distribution (`medianBucket`) when Jev sends one.
 */
export function parseAnswer(
  json: unknown,
  subgroup?: string,
  currency?: Currency,
  secondSubgroup?: string,
): StageAnswer {
  const root = json as {
    model?: unknown;
    answers?: Record<string, { choice?: unknown; confidence?: unknown; probabilities?: unknown } | undefined>;
    usage?: { input_tokens?: unknown };
  } | null;
  const inputTokens = parseUsage(json);
  const main = parseChoice(
    subgroup === undefined ? root?.answers?.group : root?.answers?.icon,
    subgroup === undefined ? groupCriteria() : emojiCriteria(subgroup),
  );
  if (main === null) throw new JevError("unknown choice");
  const result: StageAnswer = { ...main, inputTokens, model: typeof root?.model === "string" ? root.model : "unknown" };
  if (secondSubgroup !== undefined) {
    const second = parseChoice(root?.answers?.icon2, emojiCriteria(secondSubgroup));
    result.second = second && { ...second, subgroup: secondSubgroup };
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
export function runnerUp(first: ChoiceAnswer): string | undefined {
  let best: string | undefined;
  let bestProbability = SECOND_GROUP_MIN_PROBABILITY;
  for (const [key, probability] of Object.entries(first.probabilities ?? {})) {
    if (key === first.key || key === GENERIC_KEY) continue;
    if (probability >= bestProbability && (best === undefined || probability > bestProbability)) {
      best = key;
      bestProbability = probability;
    }
  }
  return best;
}

/** The app's default icon. It ends every cycle on its own, so a ranked slot for it would be wasted. */
export const GIFT_EMOJI = "🎁";

/**
 * Icon keys from both stage-two questions ranked by p(subgroup) × p(emoji | subgroup), without `none` or the wrapped
 * gift (both are 🎁), which are left out before the list is cut to MAX_ALTERNATIVES. A missing
 * distribution falls back to the question's own choice with its confidence (and the selected subgroup to stage one's
 * confidence), so without any probabilities the list is just the primary choice.
 */
export function rankAlternatives(first: ChoiceAnswer, second: StageAnswer): string[] {
  const groupProbability = (subgroup: string) =>
    first.probabilities?.[subgroup] ?? (subgroup === first.key ? first.confidence : 0);
  const scored: { key: string; score: number }[] = [];
  const add = (answer: ChoiceAnswer, subgroup: string) => {
    const weight = groupProbability(subgroup);
    const distribution = answer.probabilities ?? { [answer.key]: answer.confidence };
    for (const [key, probability] of Object.entries(distribution)) {
      if (key !== GENERIC_KEY && ICONS[key]?.emoji !== GIFT_EMOJI) scored.push({ key, score: weight * probability });
    }
  };
  add(second, first.key);
  if (second.second) add(second.second, second.second.subgroup);
  // A stable sort keeps the selected subgroup's options, in their criteria order, ahead on ties.
  return scored
    .filter((candidate) => candidate.score >= MIN_ALTERNATIVE_PROBABILITY)
    .sort((a, b) => b.score - a.score)
    .slice(0, MAX_ALTERNATIVES)
    .map((candidate) => candidate.key);
}
