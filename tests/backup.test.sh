#!/usr/bin/env bash
# backup.test.sh — the plane's dump is restorable, and a dump that is not is caught (plan 413).
#   PLANE_TEST_SOURCE_URL=postgresql://<role>@localhost/<db> bash tests/backup.test.sh
# Uses its own scratch databases and its own dump folder; the real database is never touched.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASE="${PLANE_TEST_BASE_URL:-postgresql://ymir_plane@localhost}"
SRC="plane_backup_src_$$"
WORK="$(mktemp -d)"; pass=0; fail=0
ok()  { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; }
cleanup() { psql "$BASE/postgres" -qc "drop database if exists \"$SRC\"" >/dev/null 2>&1 || psql "$BASE/template1" -qc "drop database if exists \"$SRC\"" >/dev/null 2>&1; rm -rf "$WORK"; }
trap cleanup EXIT

command -v pg_dump >/dev/null || { echo "SKIP no pg_dump here"; exit 0; }
psql "$BASE/template1" -qc "create database \"$SRC\"" >/dev/null || { echo "FAIL cannot create a scratch database"; exit 1; }
psql "$BASE/$SRC" -q >/dev/null <<'SQL'
create table threads (id text primary key, state text);
create table events (id serial primary key, thread_id text, data jsonb);
insert into threads values ('thr_a', 'archived'), ('thr_b', 'open');
insert into events (thread_id, data) select 'thr_a', '{"n": 1}'::jsonb from generate_series(1, 25);
SQL

export PLANE_DATABASE_URL="$BASE/$SRC" PLANE_DUMP_DIR="$WORK/dumps" PLANE_DUMP_KEEP=2
out="$(bash "$ROOT/bin/plane/backup.sh" dump 2>&1)"; rc=$?
dump="$(ls -1t "$WORK"/dumps/ymir-plane-*.dump 2>/dev/null | head -1)"
[ "$rc" = 0 ] && [ -f "$dump" ] && grep -q $'^events\t25$' "$dump.counts" && ok "dump writes a dump and its counts (events 25)" || bad "dump: $out"
[ "$(stat -c %a "$WORK/dumps")" = 700 ] && ok "the dump folder is the owner's only" || bad "dump folder mode"

out="$(bash "$ROOT/bin/plane/backup.sh" restore-test 2>&1)"; rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'restore proven' && ok "the newest dump restores, every count the same" || bad "restore-test: $out"

# A dump whose counts no longer match what it holds is caught.
printf 'events\t26\nthreads\t2\n' > "$dump.counts"
out="$(bash "$ROOT/bin/plane/backup.sh" restore-test "$dump" 2>&1)"; rc=$?
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q 'does not match' && ok "a mismatch is refused, by name" || bad "mismatch not caught: $out"

# A broken dump is caught.
printf 'not a dump' > "$WORK/dumps/ymir-plane-broken.dump"; printf 'x\t1\n' > "$WORK/dumps/ymir-plane-broken.dump.counts"
out="$(bash "$ROOT/bin/plane/backup.sh" restore-test "$WORK/dumps/ymir-plane-broken.dump" 2>&1)"; rc=$?
[ "$rc" = 1 ] && ok "a broken dump is refused" || bad "broken dump not caught: $out"

# The newest N are kept.
sleep 1; bash "$ROOT/bin/plane/backup.sh" dump >/dev/null 2>&1; sleep 1; bash "$ROOT/bin/plane/backup.sh" dump >/dev/null 2>&1
n="$(ls -1 "$WORK"/dumps/ymir-plane-2*.dump | wc -l)"
[ "$n" = 2 ] && ok "only the newest 2 dumps are kept" || bad "kept $n dumps"

# No scratch database is left behind.
left="$(psql "$BASE/template1" -Atc "select count(*) from pg_database where datname like 'ymir_plane_restore_%'")"
[ "$left" = 0 ] && ok "no scratch database is left" || bad "$left scratch databases left"

printf 'backup_test: %s passed, %s failed\n' "$pass" "$fail"
[ "$fail" = 0 ]
