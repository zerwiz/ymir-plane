#!/usr/bin/env bash
# backup.sh — the plane's database, dumped for the nightly backup and proven by a restore (plan 413).
#
#   bin/plane/backup.sh dump                  one dump (pg_dump custom format) and its row counts, the newest 14 kept
#   bin/plane/backup.sh restore-test [DUMP]   restore a dump (default: the newest) into a scratch database, compare
#                                             every table's rows with the counts taken at dump time, drop the scratch
#   bin/plane/backup.sh list                  the dumps that stand, newest first
#   bin/plane/backup.sh timer                 seat a user timer that dumps nightly at 03:30 (before the 04:00 backup)
#
# Where: PLANE_DUMP_DIR, default $HOME/apps/ymir-plane-data/dumps — inside the apps data folders the house's nightly backup
# takes (plan 413). The database: PLANE_DATABASE_URL, else the env file the unit reads
# (${XDG_CONFIG_HOME:-~/.config}/ymir-plane/plane.env). A dump is written to a temporary name and moved into place,
# so the backup never copies half a dump. A dump holds the plane's record, never a secret's value (the plane holds
# none).
#
# Exit: 0 done · 1 a dump or a restore failed, or the counts differ · 2 usage.
set -euo pipefail
DUMPS="${PLANE_DUMP_DIR:-$HOME/apps/ymir-plane-data/dumps}"
KEEP="${PLANE_DUMP_KEEP:-14}"
ENV_FILE="${PLANE_ENV_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/ymir-plane/plane.env}"

say() { printf 'plane-backup: %s\n' "$*"; }
die() { printf 'plane-backup: %s\n' "$*" >&2; exit 1; }

url() {
  local u="${PLANE_DATABASE_URL:-}"
  [ -n "$u" ] || u="$(awk -F= '/^PLANE_DATABASE_URL=/{sub(/^PLANE_DATABASE_URL=/, ""); print}' "$ENV_FILE" 2>/dev/null | tail -1)"
  [ -n "$u" ] || die "no PLANE_DATABASE_URL (and none in $ENV_FILE)"
  printf '%s' "${u/ecto:/postgresql:}"
}

# Every table's row count, one "table<TAB>rows" per line, sorted (the dump's own fingerprint).
counts() {
  local u="$1" t
  for t in $(psql "$u" -Atc "select tablename from pg_tables where schemaname = 'public' order by 1"); do
    printf '%s\t%s\n' "$t" "$(psql "$u" -Atc "select count(*) from \"$t\"")"
  done
}

cmd_dump() {
  local u stamp tmp out
  u="$(url)"
  mkdir -p "$DUMPS"; chmod 700 "$DUMPS"
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  out="$DUMPS/ymir-plane-$stamp.dump"; tmp="$DUMPS/.ymir-plane-$stamp.dump.tmp"
  # One snapshot: pg_dump reads the database as one transaction, so a live plane is dumped consistently.
  pg_dump --format=custom --no-owner --file "$tmp" "$u" || { rm -f "$tmp"; die "pg_dump failed"; }
  counts "$u" > "$out.counts.tmp"
  mv "$tmp" "$out"; mv "$out.counts.tmp" "$out.counts"
  # Keep the newest N.
  ls -1t "$DUMPS"/ymir-plane-*.dump 2>/dev/null | tail -n +"$((KEEP + 1))" | while read -r old; do rm -f "$old" "$old.counts"; done
  say "dumped $(du -h "$out" | cut -f1) to $out ($(wc -l < "$out.counts") tables)"
}

cmd_restore_test() {
  local dump="${1:-}" u base scratch surl got
  [ -n "$dump" ] || dump="$(ls -1t "$DUMPS"/ymir-plane-*.dump 2>/dev/null | head -1)"
  [ -n "$dump" ] && [ -f "$dump" ] || die "no dump to test (bin/plane/backup.sh dump makes one)"
  [ -f "$dump.counts" ] || die "$dump has no counts beside it; it cannot be proven"
  u="$(url)"; base="${u%/*}"
  scratch="ymir_plane_restore_$(date +%s)_$$"
  surl="$base/$scratch"
  RT_ADMIN="$u"; RT_SCRATCH="$scratch"
  trap 'psql "$RT_ADMIN" -qc "drop database if exists \"$RT_SCRATCH\"" >/dev/null 2>&1 || true' EXIT
  psql "$base/postgres" -qc "create database \"$scratch\"" >/dev/null 2>&1 || psql "$u" -qc "create database \"$scratch\"" >/dev/null
  pg_restore --no-owner --exit-on-error --dbname "$surl" "$dump" || die "pg_restore failed for $dump"
  got="$(counts "$surl")"
  if [ "$got" = "$(cat "$dump.counts")" ]; then
    say "restore proven: $(basename "$dump") — $(wc -l < "$dump.counts") tables, every row count the same"
  else
    { diff <(cat "$dump.counts") <(printf "%s\n" "$got") || true; } | sed "s/^/  /" >&2
    die "restore of $(basename "$dump") does not match its counts"
  fi
}

cmd_timer() {
  local d="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user" self
  # The unit names the installed release's copy (it follows every flip), never a working tree.
  self="${PLANE_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/ymir-plane}/current/bin/plane-backup.sh"
  [ -x "$self" ] || die "no installed copy at $self — run bin/plane/install.sh install first"
  mkdir -p "$d"
  cat > "$d/ymir-plane-dump.service" <<UNIT
[Unit]
Description=ymir-plane: the database dumped for the nightly backup (plan 413)
[Service]
Type=oneshot
ExecStart=$self dump
ExecStartPost=$self restore-test
UNIT
  cat > "$d/ymir-plane-dump.timer" <<UNIT
[Unit]
Description=ymir-plane: dump the database nightly, before the house's 04:00 backup
[Timer]
OnCalendar=*-*-* 03:30:00
Persistent=true
[Install]
WantedBy=timers.target
UNIT
  systemctl --user daemon-reload
  systemctl --user enable --now ymir-plane-dump.timer >/dev/null
  say "timer seated: $(systemctl --user list-timers ymir-plane-dump.timer --no-legend | awk '{print $1, $2, $3}')"
}

case "${1:-}" in
  dump) cmd_dump ;;
  restore-test) cmd_restore_test "${2:-}" ;;
  list) ls -1t "$DUMPS"/ymir-plane-*.dump 2>/dev/null || true ;;
  timer) cmd_timer ;;
  *) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
