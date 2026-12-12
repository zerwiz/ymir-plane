# Fix: a seat's runner reaches the heart's plane through the record doors' ward (plan 259 §15.12)

**Date:** 2026-12-12 · **Component:** plane (rooms; install) · **Plan:** 259 §15.12, 194 (#1031); with zerwiz/ymir#1093

## What was missing

The plane on the heart listens on loopback. A runner on another seat had a road (`PLANE_ROLE=runner`, the outbox)
but no way to the heart that the house allows: over the tailnet, with the record doors' bearer token, never public and
never a tunnel. And nothing kept a seat to its own work.

## What changed

- The heart's door ward guards the plane's port (zerwiz/ymir#1093) and tells the plane which seat called
  (`X-Ymir-Seat`; a caller's own header of that name is dropped).
- The plane believes that header only with `PLANE_TRUST_DOOR_WARD=1` and only from loopback (where the ward is). A
  seat through the ward **claims only its own work** and **reports only on its own runs** (403 otherwise). Without the
  header the token rules stand as before.
- `bin/plane/install.sh runner [--plane URL]` seats a runner-only unit, `ymir-plane-runner.service`: no database; the
  plane's address from the fleet registry (the heart's tailnet name, port 3897) unless one is given; this seat's
  record-door token read from the vault at each start (`door_ward.py emit`) into a runtime folder only this user can
  read, in memory; the harness settings carried over from the plane's env file. `runner-uninstall` removes it.

## Proof

- `mix test`: 127 tests, 0 failures. New: the ward's seat claims its own work and nothing else, and cannot report on
  another seat's run; untrusted, or not from loopback, or a malformed seat, the header names nobody.
- On a dev seat, end to end with the new ward code (zerwiz/ymir#1093) in front of a plane whose own runner was off:
  the ward refused a tokenless call (401); `install.sh runner` seated the runner with this seat's real door token; a
  room placed on this seat was claimed by `runner:heimdall` through the ward and archived ("Done: heimdall read:
  before"). The same run under the home's `tools.default: ask` showed the permission law live: a room that had to
  write could not, and said so.
- Afterwards the runner was pointed at the heart (the fleet registry's tailnet name).

## To switch it on, on the heart (not done here: no service on the heart is restarted by this work)

1. Merge zerwiz/ymir#1093; the heart's pin updates; restart `door-ward`; `bin/fleet/fleet-ensure.sh doors` publishes
   the plane's ward port on the tailnet.
2. In the heart's `~/.config/ymir-plane/plane.env`: `PLANE_TRUST_DOOR_WARD=1`; restart `ymir-plane`.
3. A seat's runner then claims the work placed on it: `bin/plane/install.sh runner` on that seat.
