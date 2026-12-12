# Fix: a limit costs a delay, never the run — retry at the limit, then lane fallback (plan 259 §15.4 C28, §15.5 row 10)

**Date:** 2026-12-12 · **Component:** plane (plane, rooms, runner) · **Plan:** 259 §15.6 item 4 (§15.4.4)

## What was wrong

A provider's limit was a failure like any other: retried twice on the same lane after 30 and 60 seconds, counted
against the room, then left open. On 2026-12-10 the news loop lost two slots that way.

## What changed

- `Plane.Limits` reads a provider's refusal in its own words: a **limit** (rate or plan window), an **overload**, a
  **credit** limit, or the provider being **down**; and the reset it names ("try again in 2h 13m", "Retry-After: 30",
  an ISO time). Both adapters use it.
- After a limit the plane plans the next run (`Plane.Limits.plan`):
  1. the **next lane** of the room (or thread) at once, in the same thread;
  2. every lane at its limit: **wait** until the named reset plus a minute and some jitter (or back off: from 10 s for
     an overload, from a minute otherwise), then start the lanes again;
  3. **give up** after five rounds or six hours of waiting, and open as `lane_limit`, saying why.
  A **credit** limit is never scheduled: it opens at once (money is his).
- The wait is the thread's own `not_before`, so it survives a restart; `lane` names the lane the next run takes; the
  runner honours it. A chat turn at its limit keeps its message, first in line.
- A limit is not the room's failure: it never counts toward the three that pause a room.

## Proof

- `mix test`: 97 tests, 0 failures. New: the kinds, the reset parser and the plan (unit); against the stand-in
  harness, a limit on the first lane is done on the second at once; every lane at its limit waits for the named reset
  and nothing runs before; six rounds give up and open, and the room is not paused; a credit limit opens after one
  run; a chat turn keeps its message.
