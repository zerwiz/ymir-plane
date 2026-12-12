# Fix: the canary hands the sender in the environment, so an older clone's door still seats the worker

**Date:** 2026-12-12 · **Component:** canary (the dispatch link)

## What was wrong

On one seat, at 04:12 and 04:16 on 2026-12-12, the canary called the dispatch link broken: `eindri-start could not seat the
worker (exit 2: error: unknown flag --sender …)`. The road itself was whole. From 04:31 the same canary was green again,
with no change to the canary.

The canary calls the project clone's own `bin/agents/eindri-start.sh`, on purpose: only that door knows its clone as
Ymir. A clone can stand at an older commit than the canary. That clone did not yet know the `--sender` flag, and an
unknown flag is refused. When the clone moved, the canary went green.

## What changed

- `apps/canary/lib/ymir_canary/road.ex`: the sender is handed in `YMIR_SENDER`, not as `--sender`. `eindri-start.sh`
  reads that variable as it reads the flag (since `zerwiz/ymir` `59045abb8`). An older door ignores an unknown variable,
  where it refuses an unknown flag.

## Proof

- `apps/canary/test/cycle_test.exs` adds a door that refuses `--sender` (like the older clone) and records
  `$YMIR_SENDER`. With the fix the cycle is whole and the sender arrives. On `main` the new test fails: 16 tests, 1 failure.
- `mix test` in `apps/canary`: 16 tests, 0 failures.
