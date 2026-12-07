# Gift icon Worker

A small Cloudflare Worker that picks an emoji, and optionally an approximate price, for a gift name with
[TypeSafe Jev](https://docs.typesafe.ai/primitives/choice). The app calls it
while the user types a gift name. The Jev API key stays in Cloudflare;
the app holds no secret.

## API

`POST /v1/gift-icon` with `Content-Type: application/json`, an `X-Install-ID` header
(a random per-install UUID) and `{"name": "<gift name>"}`, optionally with
`"currency": "RUB"` or `"USD"` to also get a price.

- `200 {"emoji": "🎸", "confidence": 0.82, "alternatives": ["🎸", "🎻", "🎹", "🎤", "🎧"]}`. `emoji` is `null`
  when no specific icon fits or confidence is below `MIN_CONFIDENCE`; the app then keeps its own icon.
  `alternatives` lists up to five distinct emoji in score order that the app cycles through when the user taps the
  icon: the shown `emoji` and Jev's other likely picks (see below). The shown `emoji` is not necessarily first (a
  runner-up can outscore it; the app moves it to the front itself), and the gift 🎁 is never listed. It can list
  candidates while `emoji` is `null` (low confidence, or `none` in the second stage), and is empty after `none` in the
  first. Older apps ignore it.
- `composite` (only when there is one): two or three emoji in one icon, e.g. `"🏂🧥"` for a snowboard jacket,
  with the shown `emoji` last. It is sent only alongside a shown `emoji`; newer apps show it first and draw its parts
  on a diagonal in the same tile, older apps ignore it and keep the single `emoji`.
- With `currency`, the answer also has `"price": 10000, "priceConfidence": 0.44`. `price` is a whole
  number in that currency, or `null` when Jev is not sure enough (`priceConfidence` below
  `MIN_PRICE_CONFIDENCE`) or gave no usable price. `priceConfidence` says how concentrated Jev's
  probability is around the estimate, from 0 for an even spread to 1, or is Jev's own confidence when
  it sent no distribution (see below). Requests without `currency` get the icon-only answer above, so
  older app versions are unaffected.
- `400 invalid_request`: missing or malformed install ID, name outside 2–80 characters,
  a `currency` other than `RUB` or `USD`, body over 4 KB, or not JSON.
- `429 rate_limited`, `503 budget_exhausted` or `503 unavailable`, each with `Retry-After`: until the
  next minute or day for rate limits, the next UTC day or month for a spent budget, 30 s after a
  provider failure and 5 minutes while the Worker is misconfigured or its key is rejected.

`GET /health` returns `ok`. No other routes exist, so this is not a general model proxy.

## How it works

- `scripts/build-cldr-catalog.ts` reads the pinned CLDR English/Russian annotations and Unicode
  emoji list in `eval/data/` and generates committed `src/cldr-catalog.ts`. Wrangler runs it at build
  time; the Worker imports a module and never reads files. So that an icon exists for any occasion, it keeps
  every fully-qualified emoji up to Emoji 16.0 (all faces, people, symbols, flags and ZWJ sequences such as 🧑‍⚕️,
  ❤️‍🔥 or 🏳️‍🌈) except the Component group, skin-tone and hair-style variants, and near-duplicates: gendered ZWJ
  variants (♀/♂ and man/woman sequences, whose gender-neutral person form exists), people "facing right", and
  single gendered people with a kept neutral form (👨 👩 👦 👧 👴 👵 👫 👬 👭 🤶 🧑‍🎄 🫃 🫄). Each entry retains its
  Unicode group/subgroup, both TTS names and all keywords. This gives **1,690 emoji in 99 subgroups** (899 in 64
  before). Jev Choice takes at most 255 options, so `country-flag` (259) is split by the first letter of the English
  country name into `country-flag-a-l` (136) and `country-flag-m-z` (123); stage one has 100 options and the largest
  stage two has 137 (including `none`). Every subgroup has a gift-oriented note in `SUBGROUP_NOTES` (flags mean a trip
  to that country, zodiac signs astrology gifts, faces a joke or mood). Country and subdivision flags and the `#`/`*`/10
  keycaps have no names in the base annotations, so `eval/data/cldr-derived-{en,ru}.json` holds just those entries
  from CLDR 49.0.0 `annotationsDerived` (`cldr-annotations-derived-full` on npm). Emoji presentation selectors
  (U+FE0F) are preserved.
- The manual catalog and `JEV_RUSSIAN_HINTS` switch are removed: the CLDR descriptions always include
  both languages. One catalog and one picker serve production and `eval/bench.ts`, avoiding a fallback
  that silently restores the old catalog ceiling. Stable code-point keys identify emoji; the generated
  content hash in `CATALOG_VERSION` invalidates the cache when catalog/descriptions change.
- `src/prices.ts` holds the price question: one Choice option per round price bucket in the
  currency (`rub_5000` → "About 5,000 Russian rubles"; the app keeps the same lists in
  `GiftPriceBuckets.swift`), with `PRICE_VERSION` for the cache. The buckets are ordered, so the
  estimate is the weighted median of Jev's `probabilities`, not its single top choice: for a broad
  item such as a bicycle, probability spreads over many neighbouring amounts, the top option holds
  little and Jev's own `confidence` falls to about 0, while most of the probability still lies around
  one amount. The confidence compares the probability on the median bucket and the bucket on each
  side of it with what an even spread would put there (3/15): 0 for an even spread or less, 1 when
  all of it is there. Without a usable distribution, the top choice and Jev's confidence, on the same
  0-to-1 scale, are used instead. The `jev` log line says which (`price`: `distribution`, `choice`
  or `none`). `MIN_PRICE_CONFIDENCE` is 0.05, so a price is shown unless Jev has next to no idea. When the icon is money-like
  (💸 💵 💴 💶 💷 💳 🪙 💰) and the name holds one clear amount ("Деньги 5000р",
  "5к", "$100"), that amount is returned as the price instead of a bucket, unsnapped and
  whatever the confidence; the currency is not converted.
- `src/jev.ts` makes **two sequential requests**. Stage one chooses a Unicode subgroup plus
  `none`, with uniformly structured includes/excludes/examples in English and Russian. The 64 subgroups of the
  earlier 899-emoji catalog keep their benchmarked text: all actual CLDR TTS names appear as examples, so a rare item
  cannot disappear behind a short sample list (the few that gained members keep their earlier examples and add a
  short phrase for the newcomers). The new faces, people, symbols and flags subgroups have a short note and pick one
  to four examples (`examples` in `SUBGROUP_NOTES`; country flags are described as trips, souvenirs or a language
  from that country, with four bare country names). Jev rejects any question above 32k tokens (64k per request,
  [context length](https://docs.typesafe.ai/models#context-length)), so a test keeps the subgroup question at
  52,000 characters or less (now 51,514, about 26,200 tokens). The
  optional `price` question runs alongside it. Stage two chooses only among that subgroup's emoji plus `none`.
  Instructions allow a recognizable related object, function or activity when no literal emoji exists.
  Each stage validates against exactly the options sent. `none` produces a null emoji, and the final
  confidence is the minimum of the two stage confidences; `MIN_CONFIDENCE` still gates the result.

  **Alternatives.** Jev's choice answers carry `probabilities` per option. When stage one gives a second subgroup
  (never `none`) at least 5%, stage two asks that subgroup's emoji question too, as `icon2` in the same request: Jev
  answers questions in parallel, so it costs tokens but no round trip. Candidates from both questions are ranked by
  p(subgroup) × p(emoji | subgroup); `none`, the wrapped gift 🎁 (the app ends every cycle with it) and candidates
  under 2% are dropped before at most five are kept. The primary `emoji` is still the selected subgroup's top choice,
  so the main pick works as before, 🎁 included. `alternatives` stays in score order, so a runner-up subgroup's icon
  can come before the shown `emoji`; a shown emoji the ranking dropped takes the last place. The app cycles from the
  shown icon through the others in score order, then 🎁. A missing or malformed
  distribution (not an object, a value outside 0…1, a total of 0 or above 1.1) falls back to that question's own choice and
  confidence, so without probabilities the list is just the primary; an unusable `icon2` answer only drops the
  runner-up. `none` at stage one skips stage two as before, so vague gifts get no alternatives.

  **Composite icons.** Stage one also asks `parts`, a three-option choice (1, 2 or 3 emoji) that adds almost no
  tokens: one when the gift is a single recognizable thing, two for an item with a theme, activity, place, character or
  contents ("snowboard jacket", "mug with a cat", "trip to Japan"), three for a set of three different things. Unless
  one emoji gets at least half the probability, stage two asks the next `parts` subgroups (at least 1% each) instead
  of the runner-up, as `icon2`, `icon3`, … in the same request (a flag part with its other half), at most four
  questions. The composite is the primary icon plus the top icon (15% or more within its question, a different emoji)
  of each further subgroup, subgroups of another Unicode group first (a cat mug is 😺🏺, not 🍺🏺); both flag halves
  give one part, from the more confident half. That question's own `none` does not count against a part: it asks for
  the whole gift, which is rarely a cat. Only a set of three may also use the primary subgroup's runners-up (a tea,
  coffee and chocolate set is 🍫🍵☕), so two guesses for one item (🥼🧥) never make a composite. The other parts come
  first and the item last, as the name reads. Without a second part there is no composite. The app offers each part on
  its own after the composite when the user taps the icon.

  **Country flags.** The two halves of `country-flag` (A–L, M–Z) are one subgroup to stage two: whichever half stage one
  picks, the other half is asked too, and the more confident real flag wins, because stage one cannot reliably tell
  which half a country's English name falls in (it put Japan in M–Z and the answer was 🇦🇪). The winning half is ranked
  with both halves' probability and the other half is left out of the alternatives: its spread over unrelated flags is
  noise.
  The price from stage one survives an icon `none`. Each attempt times out after 3 seconds and gets
  one retry for throttling, overload, server errors or network timeouts. A successful first stage is
  never repeated when the second stage retries. A shared seven-second deadline covers both stages
  and retries, keeping the response within the existing iOS client's eight-second timeout.

  [Jev evaluates questions in parallel](https://docs.typesafe.ai/primitives/choice), so sending the
  subgroup question and **every** subgroup's emoji question together could save one network round
  trip. It would send the whole catalog on every request and charge all those questions, including
  irrelevant groups. Sequential requests keep only the selected group in stage two, stay comfortably
  below the 255-option limit and reduce tokens. The tradeoff is an extra round trip and greedy routing:
  a wrong first-stage subgroup cannot be recovered in stage two. We pin `jev-1.14.0` after a 100-name pilot spread evenly across all five parts gave
  83% accept, versus 78% for `jev-1.13.0` with the same catalog and instructions. Both versions
  have the same published token price. The final comparison therefore includes the model upgrade.
- `src/limiter.ts` is one SQLite-backed Durable Object that admits each provider call:
  per-IP per minute, global per minute, per-install per day, and daily and monthly
  budgets. Each gift reserves all four possible attempts (two per stage) at Jev's enforced per-request ceiling
  (`JEV_MAX_REQUEST_TOKENS`, the default 64k context; the long-context header is never
  sent) and is then charged the real `usage.input_tokens`, plus the ceiling for any
  attempt that may have been billed without reporting usage. Known stage-one usage is charged even
  when stage two fails. `none` at stage one releases the unused second-stage reservation. Without a valid ceiling
  or API key the Worker fails closed.
  It caches answers for 30 days by a SHA-256 of the normalized name, catalog version, picker/instruction version,
  model (and, with a currency, the price version and currency). A reply that asked for a price but has no usable price answer
  is cached for only an hour, so one bad reply doesn't hide the price for a month. The cache table gained nullable `price` and
  `price_confidence` columns and `alternatives` and `composite` columns (icon keys as JSON), added on startup to a table
  that predates them; `PICKER_VERSION` `jev-two-stage-v4` keeps older rows, which have no composite, from being served.
  Fresh and cached answers go through the same response builder, so they are identical. Install IDs and IP addresses are counted under HMACs with a
  random key per UTC day; each key and its counters are deleted within about two days. Raw names, install IDs
  and IP addresses are not stored, and logs contain only model, token count, latency and where the price came from.
  Requests prune expired rows, and an hourly alarm does the same while the Worker is idle.

The price question adds about 15 short options, roughly 250 input tokens on top of the icon
catalog, and only to requests with a currency. Each attempt reserves the 64k request
ceiling; a gift reserves four attempts up front, and the caps stay at $0.50 a day and $3 a month.

Measured live on 2026-12-07 with `jev-1.14.0`: stage one ("букет роз" with the RUB price question, 51,514-character
subgroup question) used **26,659 input tokens** (from about 21,700 with the 899-emoji catalog), and Jev accepts it
under its 32k limit per question. A typical stage two (`plant_flower`) used 1,519 tokens; the largest possible one,
both country-flag halves as `icon` and `icon2`, used 13,653. A typical uncached gift is therefore about
28,000–31,000 tokens, about **$1.2–1.3 per 1,000 uncached gifts** (from $1.0), so the $0.50 daily cap covers about
400 uncached gifts a day. The full benchmark below measured a mean of 29,929 tokens and $1.26 per 1,000 with composite icons.

Limits and prices are `vars` in `wrangler.jsonc`. Keep TypeSafe credits prepaid with
auto-refill off, so the provider also stops at the purchased balance.

## Develop

```sh
npm ci  # Node 24 (same as CI)
npm run build:catalog
npx tsc --noEmit
npx vitest run
```

## Deploy and evaluate

Run the **Icon Worker deploy** workflow from GitHub Actions. It needs the
`CLOUDFLARE_API_TOKEN` (Edit Cloudflare Workers template) and `CLOUDFLARE_ACCOUNT_ID`
repository secrets. When the `JEV_API_KEY` repository secret exists, each deploy copies it
into the Worker's secrets with `wrangler secret put`; to rotate the key, update the
repository secret and run the workflow again.

With `run_eval`, the workflow runs `eval/cases.json` (Russian, English, mixed, typos,
brands, other languages and vague names) against the deployed Worker. Cases with `rub` / `usd`
ranges are also asked for a price in each currency (`--currency RUB|USD|both`, default both),
while the icon is judged once per case. The job summary shows icon accuracy, price accuracy
(answers inside the range, plus the share of `null` prices), the misses, latency and mean Jev
input tokens from `wrangler tail`. Requests stay paced under the per-IP limit. The `jev_model` input overrides the configured model for that deployment, so
variants can be compared; the next plain deploy restores `wrangler.jsonc`.

## Icon benchmark (unrestricted emoji)

Record icon-selection failures observed in the app in [Real-world misses](eval/real-world-misses.md), with the exact gift name, actual icon and expected result. Keep confirmed fixes there for future regression checks.

`eval/cases1000/*.json` holds ~1,000 gift names with the ideal emoji from the whole Unicode set (not
only the catalog), so the score also shows what the catalog cannot express. `eval/bench.ts` runs a
picker over them and prints accuracy by part and tag; `eval/results/<date>/` keeps every run, committed, so changes can be tracked over time.

```sh
node --experimental-strip-types eval/bench.ts --picker ceiling          # best the current catalog could do, no requests
node --experimental-strip-types eval/bench.ts --picker cldr             # local CLDR keyword match (ru + en)
mkdir -p eval/results/$(date +%F)
node --experimental-strip-types eval/bench.ts --picker worker --out eval/results/$(date +%F)/worker.json
JEV_API_KEY="$(sops decrypt ~/workspace/home/secrets/whogavewhat/jev-api-key)" node --experimental-strip-types eval/bench.ts --picker jev-two-stage --concurrency 2 --out eval/results/$(date +%F)/jev-two-stage.json
node --experimental-strip-types eval/bench.ts --compare eval/results/2026-10-27/2026-10-27-worker.json eval/results/<date>/worker.json
```

Locally the Jev key comes only from Danis's SOPS vault (`whogavewhat/jev-api-key` in
`~/workspace/home/secrets`, opened by MacPro, MacAir and Raspi); there is no plaintext copy on any machine.
Direct Jev runs default to one concurrent gift; `--concurrency 2` (up to 4) speeds up the run while
each gift still makes its two stages sequentially. Worker runs require concurrency 1 to respect its
rate limits. Results are checkpointed after every gift, retaining original case order.

`eval/data/` has the CLDR `ru` and `en` emoji annotations (plus the derived flag and keycap names) and Unicode
`emoji-test.txt` the local pickers use.

Only the normalized gift name is sent as Jev state, once per stage (and again on retries); optional
currency is encoded in the price question as before. No install ID, IP, people, dates, photos or other
user data reaches Jev. Raw names are neither logged nor stored by the Worker. The new catalog consists
of public Unicode/CLDR metadata.

### Benchmark comparison

The [2026-12-06 run](eval/results/2026-12-06/README.md) measured the current 1,690-emoji catalog
(`cldr-342bef72ac46`, picker `jev-two-stage-v3`, `jev-1.14.0`) directly on all **969 names**: **74.6% accept /
64.2% top-1**, versus 73.3% / 62.5% with the 899-emoji catalog on 2026-10-28. Direct latency p50/p90 was 552/597 ms,
mean input 29,562 tokens, estimated cost **$1.24 per 1,000 uncached gifts**, with 0 failures. It scores the primary
`emoji`; the ranked `alternatives` are not scored. The catalog ceiling on the 969 cases is 100.0% (99.8% before).

The [2026-12-07 run](eval/results/2026-12-07/README.md) with composite icons (picker `jev-two-stage-v4`) kept the
primary pick at **74.7% / 63.9%**, gave 6.3% of the names a composite, and cost **$1.26 per 1,000** (mean 29,929
tokens, p50/p90 524/568 ms).

The results below were measured with the earlier 899-emoji catalog.

The published 2026-10-27 Worker result is **70.4% accept / 59.0% top-1** on its original 1,000 rows.
The current deduplicated benchmark contains **969 names**. For an aligned comparison, replay the last
saved Worker answer per name against the current accepted labels: **70.3% accept / 59.0% top-1**.
Production confidence thresholds apply to direct `jev-two-stage` runs too. Input tokens include both
stages; failures keep reported usage plus unknown attempts. Cost uses
[TypeSafe's $0.042 per million input tokens](https://docs.typesafe.ai/models), with output tokens free;
unknown usage is conservatively charged at 65,536 tokens per attempt. Cache hits cost no Jev tokens.


The [2026-10-28 report](eval/results/2026-10-28/README.md) contains all runs and their limits.
The final full run scored **73.3% accept / 62.5% top-1**, versus the aligned old Worker's
**70.3% / 59.0%**. Mean input was 23,665 tokens; direct latency p50/p90 was 526/628 ms;
estimated cost including unknown attempts was **$1.005 per 1,000 uncached gifts** (old direct replay:
7,952 tokens and $0.334). **The 85%+ quality target remains unmet**. Danis has accepted the current result for a production
trial; 85% remains an improvement target rather than a deployment gate. The 83% model-selection pilot is exploratory and does not replace the full result.


### Prompt experiments without deploying

The **Icon Worker deploy** workflow also has a `benchmark` selector. `compare-prompts` runs the
current prompt and two simpler variants on the same 200 names chosen by a seeded shuffle.
`full-current`, `full-short` and `full-compact` run all 969 cases with the selected variant.
Every benchmark mode skips the deploy job and uses only the existing repository `JEV_API_KEY`;
Cloudflare credentials are not supplied to that job. `none` keeps the usual deploy behavior.

```sh
gh workflow run icon-worker.yml --ref feature/jev-two-stage-cldr -f benchmark=compare-prompts
# Or locally with a privately supplied key:
node --experimental-strip-types eval/prompt-study.ts --out-dir eval/results/2026-10-28/new-study
node --experimental-strip-types eval/prompt-study.ts --dry-run
```

`eval/prompt-study.ts` calls production `chooseIcon`; variants only replace question text and
criteria descriptions, preserving every choice key and the gift-name state. Gold labels are used
only after the reply. It records stage-one reachability, stage-two choices, confidence rejections,
provider failures, tokens, cost and latency. Output directories must be new dated run folders;
results are checkpointed and partial artifacts are uploaded on failure. Download the
`icon-prompt-study` artifact and commit it under `eval/results/<date>/` after each run.

The study includes the app's price question by default (`--currency RUB`); `USD` and `none` are also
available and the choice is saved in the configuration. Regular `bench.ts` keeps its historical
icon-only default and accepts `--currency RUB|USD` when measuring the current app request.

The regular benchmark now counts failed provider requests separately from intentional `null`
answers. `--compare` re-scores the last saved answer per name against the current case names and
labels, and rejects incomplete runs, so old 1,000-row runs can be compared with the current 969.
Historical raw files and their original reports stay unchanged.


The [200-case prompt comparison](eval/results/2026-10-28/actions-40660807139-1/study.md)
uses the same random sample and RUB price question for all variants: current 74.0%, short 69.0%,
compact 68.5%. Stage-one reachability falls from 88.0% to 83.5% / 82.0%, so the current production
prompt is retained. All prompts, requests, results and selection reasoning are saved alongside the report.


[Production-trial validation](eval/results/2026-10-28/production-trial.md) confirms **73.4% accept /
62.4% top-1** on all 969 cases with the app's RUB price question, no provider errors, and an estimated
**$1.015 per 1,000 uncached gifts**. Simpler prompts were measured and rejected; the production prompt
stays unchanged. The full request/trace data is in the linked Actions run folder.
