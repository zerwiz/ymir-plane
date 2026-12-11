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

## The API (loopback)

```text
GET  /rooms                    GET  /rooms/:id              GET /rooms/:id/audit?from=<iso>&to=<iso>
POST /rooms/:id/run            POST /rooms/:id/pause        POST /rooms/:id/resume     POST /rooms/reload
GET  /threads?room=&state=     GET  /threads/:id[?after=<seq>]
POST /threads/:id/retry        POST /threads/:id/dismiss {"by": "<who>"}
```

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
```

Settings for the runner (in `plane.env`): `PLANE_PI_BIN` (the real pi, not a wrapper), `PLANE_PATH` (what the run's
PATH ends with), `PLANE_SANDBOX` (`none` to turn the walls off), `PLANE_SANDBOX_RO` (folders the harness needs to
read), `PLANE_YMIR_RUNTIME` (where Ymir's catalogue and project road live).
