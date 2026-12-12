# Fix: a run's permission is read from the home's permissions file, and the walls enforce it (plan 394)

**Date:** 2026-12-12 · **Component:** plane (plane, rooms, runner) · **Plan:** 394; 259 §15.16 (394 row)

## What was missing

Plan 394 put every permission in one file, `<home>/config/permissions.yaml`, but `tools` ("read-only · ask ·
auto-edit · full", per project) was declared and enforced by nothing. Every plane run worked with full writes inside
its walls.

## What changed

- `Plane.Permissions` reads `tools` through Ymir's own reader, `bin/records/permissions.sh get tools`, with a minute's
  cache. No second store. A project's row wins over `tools.default`. With no file the door says "keep your own" and
  the plane keeps `full`; a file it cannot read narrows every run to `read-only` and says why.
- A thread narrows, never widens: its contract mode `ask` or `plan` caps it at `ask`; a plan he approved (mode `act`)
  lets an `ask` thread act.
- The plane decides the permission when it hands out the work (it holds the home); the runner enforces it with the
  walls: `read-only` and `ask` mount the workspace and the room's paths read-only; `auto-edit` writes the workspace
  only; `full` also writes the room's paths and the project's `extra_roots`. The project's `secret_paths` are hidden
  inside the workspace. The run is told its mode and where it came from, and a `permission` event records it.

## On deployment

The home's file today says `tools.default: ask`. Once this runs on the heart, a room whose project has no row of its
own plans and asks instead of acting. Give each acting room's project its row (`auto-edit` or `full`) first.

## Proof

- `mix test`: 120 tests, 0 failures. New: no file keeps `full`; a project row wins over the default; a thread
  narrows, and an approved plan lets `ask` act; an unreadable file narrows to `read-only`. Under real `bwrap`: a
  `read-only` run cannot write its workspace whatever it tries; an `auto-edit` run writes it, and the project's `.env`
  is empty inside the walls and untouched outside.
