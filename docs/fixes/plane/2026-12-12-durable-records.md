# Fix: the house's durable records in the plane — shared jobs, decisions, the PR queue (plan 392 step 3)

**Date:** 2026-12-12 · **Component:** plane · **Plan:** 392 step 3 (plans 386, 388, 391); 259 §15.16

## What was missing

Plan 392 step 3: the task queue and the durable records — shared jobs (386), decisions (388), the PR queue (391) —
belong in the plane, so nothing handed is lost across a restart and every window reads one place. The plane held
none of them.

## What changed

- Three tables, `record_jobs`, `record_decisions`, `record_prs`, each keyed by the record's own id in the house's
  door (a job piece `job.piece`, a decision `D-nnnn`, a PR `owner/repo#n`), so a second read is the same row (392
  rule 2). A job piece or a PR that leaves is kept, marked `gone` with when; a PR in a repository the door could not
  read is not marked gone (not seen is not gone). Every read, good or failed, is a row in `record_reads`.
- **No third store** (392 rule 6): each record keeps its one writer in Ymir. The plane reads `bin/fleet/job.sh show`,
  `bin/agents/decision.sh list --all --json` and `bin/forge/delivery-queue.sh prs --json` and keeps what they said; it
  writes none of them. Writing through the plane is a later step, when Ymir's doors switch to it.
- `PLANE_RECORDS=mirror` reads all three every `PLANE_RECORDS_EVERY_S` (900) in the background (the PR queue asks the
  forge for every repository and may take minutes). Off by default.
- `GET /api/v1/records` (when each door was last read), `/records/jobs`, `/records/decisions`, `/records/prs`.
- `Plane.Toon` reads the house's TOON tables (`job.sh` speaks only TOON).

## Proof

- `mix test`: 125 tests, 0 failures. New, against stand-in doors: three sources read and kept, a second read the same
  rows; a PR that left is `gone`, one in an unread repository is not; a failed door is recorded and what was read
  stands; an answered decision changes its row; the read routes.
- On a dev seat, the real doors: `decision.sh` and `job.sh` read cleanly (0 decisions, 0 job pieces on this seat
  today).
