# Two-stage CLDR gift icon benchmark — 2026-12-06

A full direct run of production `chooseIcon` on the 1,690-emoji catalog, without the Worker cache, limiter or
network hop. Raw answers: [`jev-two-stage.json`](jev-two-stage.json).

- 969 names, model `jev-1.14.0`, catalog `cldr-342bef72ac46`, picker `jev-two-stage-v3`, confidence threshold 0.35,
  icon-only requests (no currency), three gifts at a time.
- **74.6% accept / 64.2% top-1**, versus 73.3% / 62.5% on the 899-emoji catalog
  ([2026-10-28](../2026-10-28/README.md)). The 85% target is still unmet.
- Direct latency p50 / p90 552 / 597 ms; mean input 29,562 tokens per gift (both stages); 0 failed requests,
  0 client validation rejections and 0 attempts with unknown usage; estimated **$1.24 per 1,000 uncached gifts**
  at $0.042 per million input tokens.
- The scores measure the primary `emoji`. A later change that leaves the wrapped gift 🎁 out of the ranked
  `alternatives` touches neither that pick nor the catalog or picker version, so these scores still hold.

Two gift names in this run were damaged by a path search-and-replace: Jev received `workspace/life/car phone mount` and
`workspace/life/car` instead of `car phone mount` and `car`, and 16 catalog entries offered the keyword
`workspace/life/car` instead of `car`. The two names were corrected in the JSON afterwards so that `--compare` can match
them; the answers are as received.

| slice | n | accept | top-1 | null→🎁 |
|---|---:|---:|---:|---:|
| all | 969 | 74.6% | 64.2% | 13.1% |
| part=a | 200 | 77.5% | 66.0% | 9.5% |
| part=b | 199 | 72.9% | 67.3% | 16.1% |
| part=c | 197 | 82.2% | 72.1% | 7.6% |
| part=d | 193 | 72.5% | 59.6% | 13.0% |
| part=e | 180 | 67.2% | 55.0% | 20.0% |
| tag=brand | 84 | 60.7% | 57.1% | 15.5% |
| tag=en | 184 | 76.1% | 64.7% | 7.6% |
| tag=ru | 615 | 75.3% | 65.7% | 10.6% |
| tag=typo | 39 | 79.5% | 66.7% | 20.5% |
| tag=vague | 47 | 80.9% | 53.2% | 57.4% |

Reproduce from `icon-worker/` with a privately supplied `JEV_API_KEY`:

```sh
node --experimental-strip-types eval/bench.ts --picker jev-two-stage --concurrency 3 --out eval/results/2026-12-06/replay.json
```
