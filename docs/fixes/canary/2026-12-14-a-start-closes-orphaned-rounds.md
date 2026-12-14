# Fix: a start closes the rounds a restart orphaned

**Date:** 2026-12-14 · **Component:** canary

## What was wrong

A release flip or a reboot kills the canary's unit in the middle of a round. The worker still reports, but the round's
closer died with the old unit. The errand stayed open until a person closed it by hand.

## What changed

- A round writes `<id>.canary-owner` (pid and start time) before it seats a worker.
- `mix canary run` closes this seat's rounds whose owner is gone: it ends the errand as failed through
  `eindri-acclaim.sh`, then removes the pane, worktree and records. An errand that already ended is only removed.
- An errand that cannot be ended keeps its records, so the next start tries again.

## Proof

`mix test` in `apps/canary`: 22 tests, 0 failures. The acclaim and engine doors are stand-ins in the test.
