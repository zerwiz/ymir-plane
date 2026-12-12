# Fix: the machine is never overloaded — budgets per room, a seat that is busy claims nothing (plans 409, 404, 411)

**Date:** 2026-12-12 · **Component:** plane (plane, rooms, runner) · **Plan:** 409, 404, 411; 259 §15.6 item 3

## What was missing

A run had a memory cap, but nothing else kept a seat whole: a runner claimed work on a machine already out of memory
or at full load, a room could not cap its CPU, heavy work could be placed on the heart, and nobody could see a seat's
pressure.

## What changed

- **A busy seat claims nothing** (`Plane.Pressure`): before each claim the runner reads `/proc` — memory available
  below `PLANE_RUNNER_MIN_FREE_MB` (1500) or load per core above `PLANE_RUNNER_MAX_LOAD` (1.5) — and waits. It says so
  once when it starts and once when it ends, never every tick (plan 404: a failure rings once). Queued work stays
  queued; nothing is lost.
- **Every seat's pressure is seen**: the runner's heartbeat carries it; `GET /api/v1/seats` lists every seat of the
  fleet registry with its runner `live`, `silent` or `not_set` (never a guessed zero), busy or not and why, free
  memory, load per core and live runs.
- **Budgets per room**: `seat.cpu` (a CPU quota, e.g. `150%`) beside `seat.memory_max`; every run's scope also takes a
  smaller CPU share than the desk (`CPUWeight=50`). A room's detail shows its budget.
- **Heavy work is never on the heart** (plan 411): a room with `seat.heavy: true` must name its seat, and the loader
  refuses it by name when that seat's role is the heart.
- **His switch** (404) already holds: a room he paused is `off` (`pause_reason: operator`), never a need, never stale.

## Proof

- `mix test`: 89 tests, 0 failures. New: the pressure judgement (room, short of memory, overloaded, unreadable);
  a run's scope carries `MemoryMax`, `CPUWeight=50` and the room's `CPUQuota`; a heavy room on the heart and one with
  no seat are refused, one on a dev seat loads with its budget; a heartbeat makes `/seats` show the seat live and busy
  with its reason, and a seat with no runner `not_set`.
