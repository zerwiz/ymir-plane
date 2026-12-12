# Fix: the plane holds to its budget — two schedulers, modules loaded when first called (plan 409 §5)

**Date:** 2026-12-12 · **Found by:** plan 409 §5 (the lean house): the heart's plane held 221 MB against its 160 MB
budget (213 MB RSS on 2026-12-12)

## What was wrong

- **A scheduler per core.** The BEAM starts one scheduler and one dirty CPU scheduler per core, and ten dirty IO
  schedulers, each with its own allocator carriers. On the heart's 8 cores that is 32 threads; on a 28-core dev seat,
  72 threads and 228 MB. The plane's own work is HTTP, the database and timers; its heavy work runs in child processes.
- **Every module loaded at boot.** A release runs in embedded mode by default: every module of Ecto, Oban, Bandit,
  Postgrex and the rest is loaded and JIT-compiled at boot, called or not. About 80 MB of the idle plane.
- **A budget the house could not read.** `app.yaml`'s line used `cpu_idle_pct` and `disk_mb`; Ymir's box watch reads
  `memory_mb` and `idle_cpu_pct` and calls any other key invalid, so the plane's budget was never applied.

## The fix

- `rel/vm.args.eex`: `+S 2:2 +SDcpu 2:2 +SDio 4`. `ERL_FLAGS` in the unit's environment still overrides it.
- `rel/env.sh.eex`: `RELEASE_MODE` defaults to `interactive`. The release still carries every module; a module is
  loaded on its first call.
- `app.yaml`: `budget: { memory_mb: 128, idle_cpu_pct: 1 }` in the house's keys; the disk budget on its own line
  (`disk_budget_mb: 500`).
- `tests/budget.test.sh` and a CI step: the built release, against a scratch database, must stay inside the budget
  idle and in use, with its idle CPU inside the line and at most 24 threads.

## Measured (the heart's release `4f315858ead5`, run on a 28-core seat against a scratch database)

| | Before | After |
|---|---|---|
| Idle | 224 MB, 72 threads | 95 MB, 14 threads |
| In use (120 API calls) | 225 MB | 97 MB |
| Idle CPU | 0.3 % | 0.3 % |

The test fails on the old release (224 MB, 72 threads) and passes on the new settings.

## After merge

A new release and a restart of `ymir-plane.service` on the heart, by the helm. This errand restarted nothing.
