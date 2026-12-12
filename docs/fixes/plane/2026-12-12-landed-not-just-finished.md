# Fix: a thread's done is checked on the artifact — landed, with its PR (plans 387, 410; plan 259 §15.5 rows 2, 3)

**Date:** 2026-12-12 · **Component:** plane (runner, rooms) · **Plan:** 387 rule 8, 410 Part A, 259 §15.6 item 1

## What was wrong

A run that worked in a worktree could say `done` with its commits still on one disk, or with nothing pushed and no
pull request: "finished" was taken for "landed", the fault plan 410 measured across the house.

## What changed

- The plane's own proof, `landed` (`Plane.Runner.Landed`), runs on every run whose workspace is a worktree, after the
  writer's proofs, read with `git` and `gh` on the seat — never from the agent's word:
  nothing changed → holds; uncommitted changes → **owed: commit**; commits the remote lacks → **owed: push**; pushed
  with no pull request → **owed: pr**; a pull request for the branch → holds.
- A thread now carries its worktree, its branch, its PR (`pr_repo`, `pr_number`, `pr_url`) and what it still owes.
  The runner reports them as events; the plane keeps them on the thread (it works the same over the tailnet).
- A thread that owes anything stays **open** as `proof_failed`, naming `landed (owed: …)`.
- `GET /api/v1/threads/{id}/pr` reads the PR live from the forge: state (`draft`, `open`, `merged`, `closed`),
  checks (`passing`, `failing`, `pending`), sealed and by whom. With no PR it answers `{"state": "none", "owed": …}`.
  A thread in a list carries `pr` and `owed`.

## Proof

- `mix test`: 79 tests, 0 failures. Five new, against a real local git remote and a stand-in `gh`: nothing changed is
  archived; an uncommitted file is owed: commit; a commit the remote lacks is owed: push (and the panel says so);
  pushed with no PR is owed: pr; pushed with its PR is archived, carries PR 7, and the panel reads its checks as
  passing.
