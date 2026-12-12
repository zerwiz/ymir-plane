# Fix: the plane keeps the arm seated (plan 392 step 1; plan 259 §15.16, phase 1b)

**Date:** 2026-12-12 · **Component:** plane (arm) · **Plan:** 392 step 1, 259 §15.16

## What was missing

The heart restarted on 2026-11-27 and no arm came back. Ymir has a door that seats it (`bin/seat/arm-seat.sh`, unit
`ymir-arm`), but the plane, which plan 392 says runs everything that must stay alive, did not watch it.

## What changed

- A fifth app, `arm`, with one keeper (`Plane.Arm.Keeper`). It drives Ymir's own door and never seats the arm a
  second way: `status` (a TOON row; whole or not) and, in `supervise`, `ensure` (seat pi in herdr, give it the lock,
  connect the channel; it never starts a second pi or takes a lock or channel from a live holder).
- `PLANE_ARM` is `off` (the default), `watch` or `supervise`; `PLANE_ARM_EVERY_S` (60). Until the keeper has proved
  itself, Ymir's `ymir-arm` unit keeps running (plan 392 §3); `ensure` is safe beside it.
- What it does on each check:
  - not the heart — nothing (said once in the log);
  - whole — nothing; a loss still open gets an `arm.back` event and one INFO line;
  - lost, and `ensure` seats it — an **archived** thread names what was lost and that it was seated (a killed arm is
    noticed and named), no alert;
  - lost on a second check — an **open** thread (`crash`, what failed and what to do) and **one** HIGH line through
    `bin/notify/send.sh` (`--key plane-arm-<seat>`); never a second line for the same loss.
- The keeper's threads are the plane's own (`trigger: arm`, no room): they take no message and no retry
  (`409 not_now`), and are dismissed when read. A later return never closes the loss (RULES/02).

## Proof

- `mix test`: 74 tests, 0 failures; the arm's 7 run against stand-in doors (a fake `arm-seat.sh` and a fake hotline):
  off does nothing; a whole arm is left alone; off the heart nothing is seated; a killed arm that `ensure` seats is
  archived and named, with no alert; one that stays lost opens one thread and rings once, its return is said once,
  and retry and messages are refused; `watch` never calls `ensure`; a door that cannot answer counts as lost, in its
  own words.
- On a dev seat, against the real door, read-only: `status` parsed, and the keeper in `watch` said "not the heart"
  and did nothing. **`ensure` was never run against a live arm**: that proof waits for the Allfather's word, on the
  heart.
