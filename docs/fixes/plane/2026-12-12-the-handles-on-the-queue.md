# Fix: the handles on the queue — stop, interrupt, pause, resume, send now (plan 259 §15.4 C13, §15.11 row 7)

**Date:** 2026-12-12 · **Component:** plane (rooms, runner) · **Plan:** 259 §15.6 item 5 (§15.4.4)

## What was missing

A thread's queue could be edited and cancelled, but a running turn could not be stopped or interrupted, a thread could
not be held, and a queued message could not jump the line. The contract's routes answered 409 "not built yet".

## What changed

- **Stop** (`POST /threads/{id}/stop`): a live run is asked to end; the thread opens as `stopped` with its history
  kept, and its queue holds. A thread not yet started is settled at once. A stop is never the room's failure.
- **Interrupt** (`/interrupt`): the turn ends and the thread waits for the next message.
- **Pause** (`/pause`): the thread is held after its current turn (`paused`); nothing is claimed while it is held.
  **Resume** (`/resume`), or any new message, lets it go on (Cloudroom's own rule: resume is sending).
- **Send now** (`/queue/{msg}/send_now`): a queued message goes to the front.
- How a stop reaches a run on any seat: the plane marks the run; the runner's heartbeat answer names it; the runner
  ends that run through its registry of live runs (the walls and the scope go with it). It works the same over the
  tailnet.
- `actions` on a thread now offers the handles its state allows (`stop`, `interrupt`, `pause` while running; `resume`
  while paused or stopped). A paused thread's activity is `sleeping`.

## Proof

- `mix test`: 102 tests, 0 failures. New, against live stand-in runs: stop ends a sleeping turn and opens it as
  `stopped` (a message then queues it again); interrupt waits; pause during a turn leaves it `paused`, nothing is
  claimed, resume lets it go on, a new message also does; send now changes the order; a stop before the start settles
  at once.
- On a dev seat, with real pi in `bwrap`: a turn running `sleep 60` was stopped through the API; within seconds the
  thread was `open`/`stopped`, the run's outcome `stopped`, and the `sleep` gone.
- Gimlé's contract checker: 0 routes failed.
