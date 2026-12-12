# Fix: agent rooms run on pi, inside walls, and archive only on proof (plan 259 phase 2, part 1 of 2)

**Date:** 2026-12-12 · **Component:** plane · **Plan:** Ymir's plan 259 §6, §7, §12 phase 2, §15.2 rows 5, 7, 8, §15.7

## What was missing

Phase 1 ran `command` rooms only; an `agent` room opened as `not_supported`.

## What changed

- **Lanes are data** (`Plane.Lanes`): `pi` (the default) and `claude-code`, or the home's `bilskirnir/lanes.yaml`.
  A run's model is the thread's, the room's or the lane's, and must be listed by Ymir's `bin/model/catalog.sh`;
  anything else is refused before a process starts. A new provider is added to pi and the catalogue; the plane does
  not change. A `local: true` lane is skipped (it waits for the measured-down rule).
- **The pi adapter** (`Plane.Harness.Pi`): `pi --mode rpc`, one `prompt` command, the JSON event stream turned into
  events (`agent.message`, `tool.call`, `tool.result`, `agent.error`, `agent.settled`) and token counts. A provider
  at its limit is told apart from one that is down. A provider error that pi's own retry got past is cleared.
- **The run folder** holds `bilskirnir-run` (`done`, `fail`, `wake`) and the room's skills; the plane ships its own
  `self-archive` skill.
- **The workspace**: a thread whose room names a project works in a Yggdrasil worktree on `eindri/<thread id>`,
  made by Ymir's own `bin/agents/project-target.sh` in the project's clone; otherwise the run's own folder.
- **The walls** (`Plane.Runner.Sandbox`): `bwrap` with the system read-only, the user's home replaced by an empty
  folder, and only the run folder, the workspace, its git folder, the harness's state folder and the room's
  `paths` writable. The whole tree runs in the run's systemd scope with the room's memory limit. Room runs skip the
  house's context files unless the room sets `context_files: true`.
- **The verdict** (`Plane.Runner.AgentServer`): `crash` (the harness died before settling), `timeout`,
  `lane_limit` / `lane_down`, `agent_reported` (it said `fail`; this outranks a later provider error),
  `no_verdict` (it said nothing), `proof_failed` (it said `done` and a proof failed), or proven.
- **The writer's proofs** (`Plane.Runner.Proofs`): `record_changed_during_run`, `exit_zero`, `tool_output_contains`,
  run by the plane. A writer with an unknown proof kind is refused by name.

## Proof

- `mix test`: 40 tests, 0 failures. On a stand-in pi that speaks the RPC lines, every ending above is covered, as
  well as the worktree on `eindri/<thread id>` (a real git commit on that branch), the catalogue refusal (no
  process started), and the walls under real `bwrap` (a write to the home lands in scratch and never reaches the
  real home, and a file in the real home cannot be read).
- On a dev seat, on the installed plane, with real pi and `opencode-go/deepseek-v4.1-flash` inside `bwrap`:
  - **success archives**: thread `thr_wbond4cw3y` wrote its record, said `done`; both proofs (`record_changed_during_run`,
    `exit_zero`) held; archived in 20 s, 6,382 tokens in and 400 out;
  - **a killed harness opens as `crash`**: the run's scope was killed during `sleep 120`, giving exit 137;
  - **an exit with no word opens as `no_verdict`**: the agent answered "hello" and stopped;
  - **a false done stays open**: the agent ran `bilskirnir-run done` without touching the record, and the thread opened
    as `proof_failed`, naming `record_changed_during_run`.
  - The walls held: one run tried to read a file in the operator's home and got "No such file or directory".

## Found on the way

- A provider error met and then passed by pi's own retry was still failing the run as `lane_down` (seen live,
  twice). It is now cleared by the clean answer that follows.
- An agent asked to claim a false `done` refused and said `fail`; a later provider timeout then hid that. The agent's
  `fail` now outranks the provider error.
