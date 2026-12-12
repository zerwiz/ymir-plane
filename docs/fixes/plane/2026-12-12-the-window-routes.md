# Fix: the thread window's routes — files, terminal, commands, fork, move, steer, attachments (plan 259 §15.10, §15.11, §15.14)

**Date:** 2026-12-12 · **Component:** plane (rooms, runner) · **Plan:** 259 §15.4.4 (the routes the screens call)

## What was missing

Track B's screens (Gimlé's rooms surface) and track F's Library call the plane for a thread's right sidebar and its
composer. Files, terminal, commands, fork, move, steering and attachments answered "not built yet".

## What changed

- **Files** (`/threads/{id}/files`, `/file`): read on the plane's own seat from the thread's worktree (or its
  attachments), with Skrymir's rules: a path stays inside (`..`, an absolute path or a NUL is 400), at most 512 KiB of
  text, an image comes back as base64, `.git` is not listed. A thread on another seat answers 503 naming that seat.
- **Terminal**: a plane run is not a herdr pane, and it says so (`available: false`, with why); `tail` shows the run's
  last output.
- **Commands** (`/threads/{id}/commands`): the verbs this thread allows now, and the house's skills read from Ymir's
  own shelf (name and one line), never a second list.
- **Fork** (`/fork`, `at_seq`): a new thread on the same seat and project, holding the conversation so far as context.
- **Move** (`/move`, to a `seat` or a `project`): checked against the fleet and project registries; a running thread is
  not moved.
- **Steer** (`/messages` with `mode: steer`): the message reaches the running turn now. It travels like a stop: the
  runner's heartbeat answer names it, the runner writes it to the harness (`{"type": "steer"}` for the default lane,
  a user message for the second job lane), reports it delivered, and the plane marks it sent. A thread not running
  takes it as a queued message.
- **Attachments** (`attachments` on a message, at most 5 MB together): kept under the thread's `attachments/` (shown
  in Files), carried in the order to whichever seat runs the turn, written into the run's folder, and named in the
  turn's text as data, never instructions.
- Every event kind the plane writes now travels as one of the contract's types (`lane.next`, `limit.wait` and
  `steer.delivered` were missing from that map since the two pull requests before this one); a test pins the map.

## Proof

- `mix test`: 110 tests, 0 failures. New: files and file (a folder, a text, an image, a refused path, a missing
  file), a thread on another seat, the terminal's tail, commands from a stand-in shelf, fork, move (and its refusals),
  a live steer delivered through the heartbeat into the stand-in harness, attachments (kept, refused over 5 MB, handed
  to the run, listed in Files), and the event-type map.
- On a dev seat, real pi in `bwrap`: a turn in `sleep 25` was steered with "The word is heron."; the agent saw it
  arrive after its tool call (pi delivers a steer between steps) and said so.
- Gimlé's contract checker: 0 routes failed.
