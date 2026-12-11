# Fix: the plane stands — a release, a unit and /health (plan 259 phase 0)

**Date:** 2026-12-11 · **Component:** plane · **Plan:** Ymir's plan 259 §12 phase 0, §15.1

## What was missing

Plan 259 rules that recurring agent work runs in an Elixir/OTP plane of Ymir's own. No plane code existed.

## What changed

- `zerwiz/ymir-plane` was created public, Apache 2.0, with Ymir's gate pack before any code.
- An Elixir/OTP application (`:ymir_plane`): Repo (PostgreSQL), PubSub, Oban (queues `runs: 2`, `proofs`, `notify`),
  Bandit on loopback with `/health` (200 when the database answers, 503 when it does not).
- A release (`mix release`, no Erlang distribution, schedulers that do not busy-wait) and a systemd user unit
  rendered by `bin/plane/install.sh` (`Restart=always`, a memory budget, migrations before start that wait up to
  120 s for the database).
- `app.yaml` records the measured idle budget.

## Proof

- `mix test`: `/health` answers 200 with the database up; an unknown path is a 404.
- On a dev seat: `bin/plane/install.sh install` built, flipped and started the unit; `/health` answered.
- `kill -9` of the BEAM: systemd started it again and `/health` answered within 12 s.
- Idle, measured by `bin/plane/install.sh measure`: unit 120 MB, BEAM RSS 158 MB, CPU 0 %, release 65 MB,
  database 7 MB.

## Not yet proven

A real reboot of the seat. The unit is enabled under `default.target` with lingering on, so it starts at boot; the
reboot itself waits for a moment when no other work runs on the machine.
