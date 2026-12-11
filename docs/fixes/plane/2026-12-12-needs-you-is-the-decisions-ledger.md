# Fix: Needs you is the decisions ledger — an open thread is asked once (plan 388; plan 259 §15.5 row 5)

**Date:** 2026-12-12 · **Component:** plane (rooms) · **Plan:** 388, 259 §15.6 item 2

## What was wrong

An open thread was a "needs you" row only on the plane's own `/needs`: a second queue beside the house's decisions
ledger, which exists so that a decision is asked once.

## What changed

- `Plane.Decisions`: when a thread opens, the plane asks the ledger **once** through Ymir's own door
  (`bin/agents/decision.sh ask`): the question names the thread and what failed, recommends "Retry <thread>", gives
  the reason to do it, and is a `judgement` (an agent never chooses it). The decision's id is kept on the thread.
- When he retries or dismisses the thread, the plane answers that decision (`decision.sh answer <id> retry|dismiss
  --word "<who> in the plane, thread <id>"`). Both acts are events on the thread.
- A slot skipped because the last thread still ran is not asked.
- `/api/v1/needs` and every thread carry `decision_id`.
- Off unless `PLANE_DECISIONS=on`, so a dev seat's proof rooms never write the live ledger; on the heart it is on.

## Proof

- `mix test`: 82 tests, 0 failures. Three new, against a stand-in door: an open thread is asked once with its
  recommendation, and a retry answers it; a dismiss answers it and the need carries the id; off by default, nothing
  is written.
- The real door was tried against a throwaway state folder (never the live ledger): `ask` answered
  `D-0001 open: …` with exit 4, as the plane reads it.
