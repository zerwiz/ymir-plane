# Fix: the plane's database is in the nightly backup, and every dump is proven by a restore (plan 413)

**Date:** 2026-12-12 · **Component:** plane · **Plan:** 413; 259 §15.16 (413 row: "before it holds anything that matters")

## What was missing

The plane's record lived only in one PostgreSQL database on one disk. Plan 413's nightly backup takes folders, and
copies a database only with its own tool, never mid-write; nothing put the plane's database where it looks, and
nothing proved a copy would come back.

## What changed

- `bin/plane/backup.sh dump`: `pg_dump` in its custom format (one consistent snapshot of a live plane) into
  `PLANE_DUMP_DIR` (default `$HOME/apps/ymir-plane-data/dumps`, inside the apps' data folders plan 413 backs up),
  written under a temporary name and moved into place, with every table's row count beside it; the newest 14 kept;
  the folder is the owner's only.
- `bin/plane/backup.sh restore-test [DUMP]`: restores into a scratch database, compares every table's rows with the
  counts taken at dump time, says so by name when they differ, and always drops the scratch.
- `bin/plane/backup.sh timer`: a user timer at 03:30 (before the house's 04:00 backup) that dumps and then proves
  the dump. The unit names the installed release's copy (`current/bin/plane-backup.sh`, which `install.sh` now ships),
  never a working tree.
- CI runs the backup test against its own PostgreSQL 18, the same major version as the runner's tools (a dump
  restores only into a server of its tools' version).

## Proof

- `bash tests/backup.test.sh`: 7 passed, against scratch databases (the real one untouched): a dump and its counts;
  the folder's mode; the newest dump restores with every count the same; a dump whose counts no longer match is
  refused by name; a broken dump is refused; only the newest N are kept; no scratch database is left.
- On a dev seat, the real plane database: the timer's service ran from the release, dumped 16 tables (72 KB) and
  proved the restore.
