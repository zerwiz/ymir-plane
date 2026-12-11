# Fix: rooms, threads and the scheduler — command rooms run on the plane (plan 259 phase 1)

**Date:** 2026-12-12 · **Component:** plane · **Plan:** Ymir's plan 259 §4, §5, §7, §12 phase 1, §15.2 rows 2, 12, 13

## What was missing

The plane stood (phase 0) but ran nothing: no record of rooms, threads, runs or events, no scheduler.

## What changed

- **Records** (`priv/repo/migrations/…_rooms_threads_runs_events.exs`): `rooms`, `writers` (one record, one writer,
  one room), `threads` (unique per room and slot), `runs`, `events` (append-only, masked, idempotent by request id),
  `wakes`.
- **The loader** (`Plane.Rooms.Loader`, every 60 s and `POST /rooms/reload`) reads `<home>/bilskirnir/rooms/<id>/room.yaml`
  and `<home>/bilskirnir/writers/<id>.yaml`. A broken room is refused by name with its reason; the rest load. Projects
  are checked against the home's project registry and seats against the fleet registry — never a second list.
- **The scheduler** (`Plane.Scheduler`, every 30 s): cron in an IANA zone, one thread per due slot, a catch-up thread
  that lists the slots missed while the plane was down, a visible `skipped_overlap` thread when the last one still
  runs. The unique index makes a doubled slot impossible.
- **Command rooms** (`Plane.Runs`, `Plane.Runs.CommandServer`): the program runs in its own systemd scope with the
  room's memory limit (or its own process group where no user systemd answers); its output becomes events; the room's
  time limit stops the whole tree. Exit 0 archives; anything else leaves the thread open with a named reason.
- **One active run per room**, the `runs` queue capped at two, **retry after 30 s then 60 s**, and **the third failed
  run in a row pauses the room** with a reason.
- **The plane's own restart** (`Plane.Boot`): every run recorded as live is closed, its thread opened as
  `plane_restart`, its leftover scope stopped, and its Oban job cancelled.
- **The API** on loopback: rooms (list, detail, run now, pause, resume, reload, slot audit), threads (list, detail with
  runs and events, retry, dismiss). Writes need the `PLANE_API_TOKEN` when it is set and refuse a browser origin.
- **`/health`** adds rooms, paused rooms, open and live threads, the newest thread's age and refused rooms.

## Proof

- `mix test`: 29 tests, 0 failures. Among them:
  - a room every 10 minutes over 24 simulated hours, the clock moving in uneven 5–75 s steps: **144 threads, every slot
    once, all archived**; the slot audit agrees;
  - a plane down for 35 minutes: one catch-up thread with the three missed slots written in it;
  - a failing run: retries at 30 s and 60 s, then the thread opens as `crash` and the room pauses;
  - a run past its limit is stopped (the process is gone) and opens as `timeout`;
  - a live run whose plane vanished opens as `plane_restart`, and its process is gone.
- On a dev seat, the installed plane: a five-minute run was started, the BEAM was killed with `kill -9`, and after
  systemd started it again the thread was `open` / `plane_restart`, its scope (`MemoryMax` 1 GB) was stopped and no
  process was left.
- On a dev seat, a real room every 10 minutes from 2026-12-11 22:00 UTC; the 24-hour audit
  (`GET /rooms/tick10/audit?from=…&to=…`) is read on 2026-12-12 after 21:50 UTC.

## Found on the way

A command that ends at once can close its port before the plane asks for its pid. That was read as a failure to
start; it is now a normal run (a test caught it: one of 144 slots failed).
