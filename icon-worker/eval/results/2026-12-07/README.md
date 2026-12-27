# Two-stage CLDR gift icon benchmark with composite icons — 2026-12-07

A full direct run of production `chooseIcon` (picker `jev-two-stage-v4`: the `parts` question, composite icons, both
country-flag halves in stage two) on the 1,690-emoji catalog `cldr-342bef72ac46`, without the Worker cache, limiter or
network hop. Raw answers: [`jev-two-stage.json`](jev-two-stage.json).

- 969 names, model `jev-1.14.0`, confidence threshold 0.35, icon-only requests (no currency), three gifts at a time.
- **74.7% accept / 63.9% top-1** for the primary `emoji`, versus 74.6% / 64.2% for `jev-two-stage-v3`
  ([2026-12-06](../2026-12-06/README.md)): the composite work leaves the main pick where it was.
- **61 composite icons (6.3%)**, 2 of them of three emoji, e.g. набор для суши → 🥢🍣, билеты в театр → 🎭🎟️,
  комбинезон для собаки → 🐕🧥, цветы и конфеты → 🍬💐, путёвка в Турцию → 🏖️🇹🇷. Composites are not scored.
  This run predates two council fixes that only make composites rarer: a two-part gift no longer pairs two guesses
  from the item's own subgroup, and a flag part takes the more confident half.
- Direct latency p50 / p90 524 / 568 ms; mean input 29,929 tokens per gift (+1.2%); 0 failed requests, 0 client
  validation rejections and 0 attempts with unknown usage; estimated **$1.26 per 1,000 uncached gifts** at $0.042 per
  million input tokens.

Two gift names in this run were damaged by a path search-and-replace: Jev received `workspace/life/car phone mount` and
`workspace/life/car` instead of `car phone mount` and `car`, and 16 catalog entries offered the keyword
`workspace/life/car` instead of `car`. The two names were corrected in the JSON afterwards so that `--compare` can match
them; the answers are as received.

| slice | n | accept | top-1 | null→🎁 |
|---|---:|---:|---:|---:|
| all | 969 | 74.7% | 63.9% | 12.9% |
| part=a | 200 | 77.5% | 66.5% | 10.5% |
| part=b | 199 | 72.4% | 67.3% | 15.6% |
| part=c | 197 | 81.2% | 71.1% | 7.1% |
| part=d | 193 | 72.5% | 57.0% | 12.4% |
| part=e | 180 | 69.4% | 56.7% | 19.4% |
| tag=brand | 84 | 64.3% | 59.5% | 14.3% |
| tag=en | 184 | 76.6% | 65.2% | 7.1% |
| tag=ru | 615 | 74.8% | 65.0% | 10.2% |
| tag=typo | 39 | 79.5% | 66.7% | 17.9% |
| tag=vague | 47 | 80.9% | 48.9% | 63.8% |

Reproduce from `icon-worker/` with a privately supplied `JEV_API_KEY`:

```sh
node --experimental-strip-types eval/bench.ts --picker jev-two-stage --concurrency 3 --out eval/results/2026-12-07/replay.json
```
