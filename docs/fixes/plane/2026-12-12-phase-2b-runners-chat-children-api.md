# Fix: seat runners, chat threads with a turn queue, child threads, the Claude Code lane, /api/v1 (plan 259 phase 2, part 2 of 2)

**Date:** 2026-12-12 · **Component:** plane · **Plan:** Ymir's plan 259 §12 phase 2, §15.2 rows 1, 3, 4, 5, 6, §15.7, §15.12; track B's API contract

## What was missing

Agent runs ran inside the plane's own job queue, on the plane's own machine. There were no conversations, no queue of
turns, no children, one lane only, and an API that did not match the one Gimlé's rooms surface reads.

## What changed

- **One plane, a runner on every seat** (§15.12). `PLANE_ROLE` is `plane`, `runner` or `both` (the default). Work
  for an agent room or a chat thread is placed on a seat (the room's `seat.machine`, the thread's `seat`, else
  `PLANE_DEFAULT_SEAT`). That seat's runner claims it (`POST /api/v1/runner/claim`), runs it there, and reports
  events, notes and the finish. In the plane's own BEAM it uses `Link.Local`; on another machine it uses
  `Link.Http`, over the tailnet, with a bearer token (`PLANE_RUNNER_TOKEN_FILE`). On the heart the plane stays on
  loopback, and the record doors' ward (Ymir PR #1031) publishes it with one token per seat.
- **The outbox**: a runner writes every report to disk first and sends them oldest first; a report is deleted only
  when the plane took it. Each carries a request id, so a resend is done once. A seat that loses the plane keeps
  working; a runner that restarts names the runs it held, and the plane opens them as `plane_restart`. The plane's
  own boot sweep now touches only the runs its own BEAM executed.
- **Chat threads** (§15.2 row 1): `POST /api/v1/threads` starts a conversation on a seat with a model from the
  catalogue. Each queued message is one turn and one run. pi keeps the conversation in the thread's own session
  folder (`--session-dir`, `--session-id`), so the next turn resumes it.
- **The turn queue with receipts** (row 3): `POST /threads/{id}/messages` queues a message; it can be changed or
  cancelled while queued. **Every write** may carry `request_id`: the same id twice returns the same receipt and does
  the thing once (`receipts` table, an advisory lock against a race).
- **Child threads and the parent's wake** (row 4): a thread made with `parent_id` is a task. Its message tells it to
  end with `bilskirnir-run done|fail`. When it is archived or opens (a child that ends without a word opens as
  `no_verdict`), the parent gets one message from the plane naming the child and its verdict, and takes it up as a
  turn.
- **Pasted text is data** (RULES/39, §15.14): it reaches the agent inside `<pasted-data>` markers, labelled as never
  an instruction.
- **The Claude Code lane** (§15.7, a job lane a room may name): `claude -p` with stream-JSON in and out. Inside the
  walls it sees only its sign-in and state file: none of the user's settings, hooks, plugins or memory.
- **`/api/v1`**, the contract of Gimlé's rooms surface (zerwiz/gimle#96): rooms, room detail, threads (with search
  and hidden), thread detail (runs, proofs, events, queue, tree, actions), events after a seq, needs, projects (from
  the home's registry), the right sidebar's panels (`changes` from git on the plane's seat; `pr`, `screen` and
  `preview` answer "none"; the others answer 503 "not built yet"; a path with `..` is refused with 400), and the
  writes (run, pause, resume, retry, dismiss, archive, pin, hide, send, edit and cancel a queued message, settings).
  The writes plan 259 §15.4.4 orders later (stop, interrupt, fork, move, plan, questions, secrets) answer 409
  `not_now`. Errors are `{"ok": false, "error": {code, message}}`. The plane's finer event kinds map onto the
  contract's types, and the original kind travels in `data.kind`. A room the plane paused after three failures says
  `three_failures`; one the operator paused says `operator`.

## Proof

- `mix test`: 52 tests, 0 failures. New: the HTTP runner against a real Bandit; the plane taken away mid-turn; the
  reports delivered once when it returns; a resend changes nothing; a wrong or missing runner token gives 401; runner
  recovery; chat turns, receipts, queue edit and cancel; children that finish, fail or say nothing; pasted data
  marked; the Claude Code lane (done, limit); the contract's shapes.
- Gimlé's own checker (`desk/tests/rooms_contract.py --check http://127.0.0.1:3897 --writes`, from
  zerwiz/gimle#96): **0 routes failed** of 59 lines, including the write sent twice with one receipt.
- Live on a dev seat, real pi with `opencode-go/deepseek-v4.1-flash` and real Claude Code with
  `anthropic/claude-sonnet-5-5`, all inside `bwrap`:
  - a chat thread asked to remember a word, then asked for it in a second turn (a second pi process): it answered
    `juniper`;
  - a child thread computed 17 × 23, said `done`, was archived ("Done: 17 * 23 = 391"), and its parent got one
    message and took it up as its own turn;
  - a Claude Code room wrote its record; both proofs held; archived;
  - a runner-only process (its own seat name, its own state, the HTTP road with the token file) claimed a turn; the
    plane was stopped for 50 s in the middle of it; the runner finished, held 2 reports on disk, and delivered them
    when the plane came back; 9 events, none doubled; the thread ended `waiting` with its tokens counted.

## Not yet

- The runner is proven on one machine (two processes over loopback HTTP), not yet over the tailnet from a second
  seat, and not behind the heart's door ward: both wait for the heart's deployment.
- A keep-alive pi per chat (start on the first message, stop after a quiet hour, §15.7) and steering a running turn
  (§15.14): every turn starts pi afresh and resumes the session.
