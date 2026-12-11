# Fix: one OTP umbrella — the plane is plan 392's plane (plan 259 §15.16)

**Date:** 2026-12-12 · **Component:** plane · **Plan:** Ymir's plan 259 §15.16, plan 392

## What was wrong

Plan 259 §15.16 rules that `zerwiz/ymir-plane` is plan 392's Elixir plane: one OTP umbrella with an app per concern.
Phases 0 to 2 were built as one application.

## What changed

The code moved, unchanged in behaviour, into three apps (the arm and the canary join in their own pull requests):

| App | Holds | Depends on |
|---|---|---|
| `plane` | Repo and migrations, PubSub, Oban, the home's registries, schedules, receipts, masks, Ymir's doors, process control, `Plane.Role` | — |
| `rooms` | rooms, writers, threads, runs, events, the work door, the scheduler, the boot sweep, command runs, the HTTP door and `/api/v1` | `plane` |
| `runner` | lanes, harness adapters, the walls, the run folder, proofs, the agent server, the link (local or HTTP), the outbox, the loop; `bilskirnir-run` and the skills | `plane`, `rooms` |

- No cycle: `rooms` never compiles against `runner`. Who this BEAM is (`plane`, `runner`, `both`) is `Plane.Role`, in
  `plane`; the prompt text is read by `Definition`; the skills are found in the runner's priv at run time.
- Each app starts only what its role needs: a runner-only seat starts no Repo, no Oban and no HTTP door.
- One release (`ymir_plane`) carries the three apps; `bin/plane/install.sh` builds it from `apps/`.
- The tests moved with their code: `plane` 7, `rooms` 22, `runner` 23. A runner test uses `Plane.RunnerCase`
  (the home of `Plane.HomeCase` plus the runner's own drain).

## Proof

- `mix compile --warnings-as-errors` and `mix test` at the root: 52 tests, 0 failures.
- On a dev seat: release 0.2.0 built and flipped in; `/health` ok; the 10-minute room kept every slot across the
  restart; a real agent room (`hello`) archived with both proofs holding.
