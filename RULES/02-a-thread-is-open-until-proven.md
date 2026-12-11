# Rule 02 — a thread is open until proven otherwise

## What the rule says

The plane runs recurring agent work as **rooms**. Every firing of a room opens a **thread**. A thread is archived only
when success is proven by the plane itself: the agent said it was done, the harness exited cleanly, and every proof of
the room's writer holds. Anything else leaves the thread **open, with its reason**. An agent's own word proves nothing.

## Why

A self-declared success is the fault this plane exists to fix. An open thread means "look at me"; an archived one
means "done, and shown to be done".

## How it is kept

- The thread's state machine (`apps/rooms/lib/plane/threads.ex`) is the only code that archives, and it archives only on a
  verdict of `:proven`.
- Every reason a thread stays open has a name (`plane_restart`, `crash`, `no_verdict`, `proof_failed`, …), and a test
  proves each one.
- A later success never closes an earlier failure. The operator dismisses it or retries it.

## CHANGE LOG

- **2026-12-11** — written with the first code (Ymir's plan 259 §7).
- **2026-12-12** — the path of the state machine updated for the umbrella (`apps/rooms/`); the rule is unchanged.
