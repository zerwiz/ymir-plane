# Performance: what the plane holds and burns

Plan 409 §5 (Ymir's lean-house round) measures every app once, fixes its waste, and leaves a budget behind. The
budget line is in `app.yaml` (`budget: { memory_mb, idle_cpu_pct }`, the keys Ymir's box watch reads), and
`tests/budget.test.sh` holds the built release to it in CI.

## 2026-12-12

Measured on the heart (8 cores, read-only) and with the heart's release `4f315858ead5` on a 28-core dev seat against a
scratch database.

| | Before | After |
|---|---|---|
| The heart, live | 213 MB RSS (142 anonymous, 59 JIT code), 32 threads, 0.9 % of a core | |
| Idle, 28 cores | 224 MB, 72 threads, 0.3 % | 95 MB, 14 threads, 0.3 % |
| In use, 28 cores | 225 MB | 97 MB |

What changed: two schedulers (`rel/vm.args.eex`) and modules loaded when first called (`rel/env.sh.eex`).
What is left at rest: the runner's 2 s tick and Oban's 1 s stager poll, 0.3 % of a core together.

Budget: `memory_mb: 128`, `idle_cpu_pct: 1`.

## CHANGE LOG

- **2026-12-12** — opened by Ymir's lean-house round (plan 409 §5).
