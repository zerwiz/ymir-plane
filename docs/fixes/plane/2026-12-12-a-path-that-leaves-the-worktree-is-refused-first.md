# Fix: a path that leaves the worktree is refused with 400 before the thread is looked up

**Date:** 2026-12-12 · **Component:** plane (rooms, the thread window's panels)

## What was wrong

Gimlé's contract check (`desk/tests/rooms_contract.py --check`) failed its row `GET /file refuses ..`: the plane answered
404, and the contract wants 400. The check asks the first thread the plane lists, or a placeholder id when it lists none.
`Plane.Web.Panels.answer/3` looked the thread up first, so a `..` path asked of a thread that did not exist answered
`404 not_found` and was never judged as a path at all.

## What changed

- `apps/rooms/lib/plane/web/panels.ex`: for `files` and `file`, a path that leaves the worktree (`..`, an absolute path,
  a NUL) is refused with `400 bad_path` before the thread lookup. A safe path asked of a missing thread is still 404.

## Proof

- `apps/rooms/test/plane/api_test.exs`: a `..` asked of no thread answers `400 bad_path`, and a safe path asked of no
  thread answers `404 not_found`. On `main` the first row fails.
- `mix test` against PostgreSQL 17: all suites pass (114 tests, 0 failures). `mix format --check-formatted` and
  `mix compile --warnings-as-errors` are clean.
