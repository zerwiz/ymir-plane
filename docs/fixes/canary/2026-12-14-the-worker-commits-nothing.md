# Fix: the canary's worker is recorded as one that commits nothing

**Date:** 2026-12-14 · **Component:** canary

## What was wrong

The worker was seated as a ship errand. The canary tells it to commit nothing, so the arm called it "false-done".

## What changed

After the dispatch, the canary records the errand as `kind=scout` and `mode=scout`. The arm and the terminal act already
exempt both. `eindri-start.sh` has no flag for this: its `--kind` names the harness, and it does not pass the engine's
`seat --kind scout`. When it does, the canary can ask for it instead of rewriting the record.

## Proof

`cycle_test.exs`, "the worker is recorded as one that commits nothing".
