# The plane

The plane is a small service that runs a house's recurring agent work. It keeps its record in PostgreSQL and answers
on loopback only.

## Install and run

```bash
bin/plane/install.sh install     # build a release of HEAD, flip it in, seat and start the unit, prove /health
bin/plane/install.sh status      # the unit, the release it runs, and /health
bin/plane/install.sh measure     # idle memory, release size, database size
```

The database and its role are made once by the machine's owner:

```bash
psql -h localhost -U postgres -c "CREATE ROLE ymir_plane LOGIN CREATEDB"
psql -h localhost -U postgres -c "CREATE DATABASE ymir_plane OWNER ymir_plane"
```

Settings live in `~/.config/ymir-plane/plane.env` (written once, never overwritten): `PLANE_DATABASE_URL`,
`PLANE_PORT` (default 3897), `PLANE_BIND` (default `127.0.0.1`).

## /health

`GET /health` answers `200` with `{"status":"ok","database":"ok",...}`, or `503` with the database's error when it
does not answer. The canary on another machine reads it.

## Rooms

A room is a folder in the operator's home: `<home>/bilskirnir/rooms/<id>/room.yaml` (see
`examples/rooms/example-command/`). `PLANE_ROOMS_DIR` and `PLANE_WRITERS_DIR` point elsewhere, for a test.

| Field | Meaning |
|---|---|
| `kind` | `command` (a program, no model) or `agent` |
| `schedule` | `{cron, timezone}`; leave it out for a room that only runs when asked |
| `command` | an argv list, or one string run by `/bin/sh -c` |
| `timeout`, `seat.memory_max` | the run is stopped past its time; its scope cannot use more memory |
| `retry` | `{delays: [30s, 60s], pause_after: 3}` (the defaults) |
| `project`, `seat.machine` | checked against the home's project registry and fleet registry |
| `writer` | the one writer this room owns (a record has one writer) |

## Threads

Every firing opens a thread. A thread is **archived only when its success is proven** (for a command room: exit 0).
Anything else leaves it **open, with its reason** and two lines: what failed, and what to do.

| Reason | When |
|---|---|
| `crash` | the program exited non-zero (retried after 30 s and 60 s first) |
| `timeout` | the room's time limit passed (retried too) |
| `spawn_failed` | the program could not be started |
| `plane_restart` | the plane stopped while the run was live |
| `skipped_overlap` | the room's last thread was still running at this slot |
| `not_supported` | the room's kind has no lane on this plane yet |

Three failed runs in a row pause the room. A later success never closes an earlier failure: retry it or dismiss it.

## The API

`/health` and `/api/v1`, the contract Gimlé's rooms surface reads (zerwiz/gimle `docs/reference/bilskirnir-plane-api.md`).
Errors are `{"ok": false, "error": {"code", "message"}}`. Every write may carry `"request_id"`: sent twice, it is done
once and answers the same receipt. `X-Bilskirnir-Actor` names who acted. With `PLANE_API_TOKEN` set, every route needs
`Authorization: Bearer <token>`.

```text
GET  /api/v1/rooms           GET /api/v1/rooms/:id         GET /api/v1/rooms/:id/audit?from=&to=
POST /api/v1/rooms/:id/run   POST /api/v1/rooms/:id/pause  POST /api/v1/rooms/:id/resume   POST /api/v1/rooms/reload
GET  /api/v1/threads?q=&state=&room=&parent=&hidden=1      GET /api/v1/threads/:id     GET /api/v1/threads/:id/events?after=
POST /api/v1/threads {"text", "model", "seat", "project", "parent_id", "pasted"}         a chat, or a child
POST /api/v1/threads/:id/messages {"text", "pasted"}       POST /api/v1/threads/:id/queue/:msg/edit|cancel
POST /api/v1/threads/:id/retry|dismiss|archive|pin|unpin|hide|unhide|settings
GET  /api/v1/needs           GET /api/v1/projects          GET /api/v1/threads/:id/changes|pr|files|terminal|screen|preview
```

## Seats and runners

The plane holds the one record. Agent work is placed on a seat, and that seat's runner runs it:

```bash
# on another machine, the runner only (no database), talking to the plane over the tailnet
PLANE_ROLE=runner PLANE_SEAT=<this seat> PLANE_URL=<the plane's tailnet door> \
PLANE_RUNNER_TOKEN_FILE=<this seat's token file> bin/ymir_plane start
```

A runner writes its reports to an outbox on disk and sends them when the plane answers, so a laptop that loses the
road keeps working and loses nothing. `PLANE_RUNNER_SLOTS` (default 2) caps its live runs.

## Agent rooms

```yaml
id: example-agent
kind: agent
schedule: { cron: "0 6 * * *", timezone: Etc/UTC }
seat: { lanes: [pi], model: <provider/model from bin/model/catalog.sh>, timeout: 30m, memory_max: 1500M }
skills: [self-archive]          # the plane's own skill: end with bilskirnir-run done|fail
writer: <writer id>             # its proofs decide whether "done" is true
project: <project id>           # work in a worktree on eindri/<thread id> in that project's clone
paths: [<a folder the run may write>]
read: [<a folder the run may read>]   # the walls hide the home; these are shown again, read-only
```

The run sees `bilskirnir-run` on its PATH:

```sh
bilskirnir-run done --summary "<one line>"   # claim success; the plane checks the proofs
bilskirnir-run fail --reason "<one line>"    # say it could not
```

A writer (`<home>/bilskirnir/writers/<id>.yaml`):

```yaml
id: example-writer
record: <the file it owns>
command: <the program that writes it>
proof:
  - record_changed_during_run: true
  - exit_zero: "<command> --check <record>"
  - tool_output_contains: "ok-marker"
  - shadow_walls: true            # only for a room in shadow (below)
```

A `command` room with a writer is proven the same way: exit 0 and every proof.

Settings for the runner (in `plane.env`): `PLANE_PI_BIN` (the real pi, not a wrapper), `PLANE_PATH` (what the run's
PATH ends with), `PLANE_SANDBOX` (`none` to turn the walls off), `PLANE_SANDBOX_RO` (folders the harness needs to
read), `PLANE_YMIR_RUNTIME` (where Ymir's catalogue and project road live).

## A room in shadow

A job moves into the plane **beside** whatever runs it today, for a set number of days, and in that time it must
never write the live record. Its prompt or command stays the same; its surroundings change:

```yaml
shadow:
  ends: "2026-12-19"              # when its days in shadow end; the switch itself is the operator's
  mounts:                         # optional
    - live: <live folder>         # the folder the run believes it writes
      shadow: <shadow folder>     # what it writes instead
      seed: [record.json]         # copied from live into the shadow before each run
```

- With `mounts`, the run is walled (`bwrap`) and each shadow folder is mounted over its live one, so the run's own
  paths land in the shadow. An agent room keeps its usual walls; a `command` room sees the whole system read-only
  and may write only its shadow folders. A seat that cannot build walls (no bwrap, or bwrap refused by the
  system, as on Ubuntu 24.04 without an AppArmor profile for it) opens the thread as `shadow_unwalled` and runs
  nothing.
- Before each seed, the file the last run left is kept in `<shadow>/.history/` (the newest 50), so the shadow can be
  read side by side with the live record.
- The room's writer must name a record inside a shadow folder and carry `shadow_walls: true`. A plane that does not
  know shadows refuses that proof, so the room can never run unwalled there.
- Every run writes a `shadow` event first ("SHADOW until …"), and `/rooms` shows `shadow: {ends}`.
- The switch: drop the `shadow` key and point the writer at the live record.

## The arm keeper (plan 392 step 1)

`PLANE_ARM=watch` or `supervise` in `plane.env` (default `off`). Every minute the plane asks Ymir's
`bin/seat/arm-seat.sh status`; in `supervise` a lost arm is seated again with `arm-seat.sh ensure`. A loss it mended
is an archived thread that names it; a loss that stays is an open thread and one alert; its return is said once.
