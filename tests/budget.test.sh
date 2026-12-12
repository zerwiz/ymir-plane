#!/usr/bin/env bash
# budget.test.sh — the built plane holds to its budget in app.yaml, idle and in use (plan 409 §5, 2026-12-12).
#
# Measured 2026-12-12: the heart's plane held 213 MB against a 160 MB budget, and on a 28-core seat 228 MB and 72
# threads. Two schedulers (rel/vm.args.eex) and a release that loads modules when first called (rel/env.sh.eex)
# brought it to 96 MB idle and 98 MB in use. This starts the BUILT release against a scratch database, lets it rest,
# drives the API, and fails when the BEAM's memory or idle CPU passes the budget line.
#
#   bash tests/budget.test.sh [release dir]     # default _build/prod/rel/ymir_plane
#
# Env: PLANE_BUDGET_DATABASE_URL (a database that exists; default ecto://ymir_plane@localhost/ymir_plane_budget),
#      PLANE_BUDGET_PORT (default 13897), PLANE_BUDGET_REST_S (default 30).
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
rel="${1:-$here/_build/prod/rel/ymir_plane}"
port="${PLANE_BUDGET_PORT:-13897}"
rest="${PLANE_BUDGET_REST_S:-30}"
fail=0
ok()  { printf 'ok - %s\n' "$1"; }
bad() { printf 'not ok - %s\n' "$1"; fail=1; }

grep -qE '^\+S 2:2$' "$here/rel/vm.args.eex" && ok "the release runs two schedulers" || bad "rel/vm.args.eex does not cap the schedulers"
grep -q 'RELEASE_MODE="${RELEASE_MODE:-interactive}"' "$here/rel/env.sh.eex" && ok "the release loads modules when first called" \
  || bad "rel/env.sh.eex does not default RELEASE_MODE to interactive"
mem_mb="$(sed -nE 's/^  memory_mb: *([0-9]+).*/\1/p' "$here/app.yaml" | head -1)"
cpu_pct="$(sed -nE 's/^  idle_cpu_pct: *([0-9.]+).*/\1/p' "$here/app.yaml" | head -1)"
[ -n "$mem_mb" ] && [ -n "$cpu_pct" ] && ok "app.yaml declares memory_mb $mem_mb and idle_cpu_pct $cpu_pct" \
  || { bad "app.yaml has no budget: { memory_mb, idle_cpu_pct }"; exit 1; }
[ -x "$rel/bin/ymir_plane" ] || { bad "no built release at $rel (MIX_ENV=prod mix release)"; exit 1; }

t="$(mktemp -d)"
export PLANE_DATABASE_URL="${PLANE_BUDGET_DATABASE_URL:-ecto://ymir_plane@localhost/ymir_plane_budget}"
export PLANE_PORT="$port" PLANE_BIND=127.0.0.1 PLANE_HOME_DIR="$t/home" PLANE_STATE_DIR="$t/state" PLANE_ARM=off
export PLANE_YMIR_RUNTIME="$t/no-ymir" RELEASE_TMP="$t/tmp"
mkdir -p "$t/home" "$t/state"
"$rel/bin/ymir_plane" eval "Plane.Release.migrate()" >"$t/migrate.log" 2>&1 || { bad "migrations: $(tail -3 "$t/migrate.log")"; exit 1; }
"$rel/bin/ymir_plane" start >"$t/plane.log" 2>&1 &
cleanup() { [ -n "${pid:-}" ] && kill "$pid" 2>/dev/null; sleep 2; rm -rf "$t"; }
trap cleanup EXIT
pid=""
for _ in $(seq 90); do
  curl -sf "http://127.0.0.1:$port/health" >/dev/null && break; sleep 1
done
pid="$(ss -ltnpH "sport = :$port" 2>/dev/null | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2)"
[ -n "$pid" ] || { bad "the plane did not answer on :$port ($(tail -3 "$t/plane.log"))"; exit 1; }
rss() { awk '/^VmRSS/{print int($2/1024)}' "/proc/$pid/status"; }
ticks() { awk '{print $14+$15}' "/proc/$pid/stat"; }

sleep 10                                  # boot settles
a="$(ticks)"; sleep "$rest"; b="$(ticks)"
idle_mb="$(rss)"
idle_pct="$(awk -v d="$((b - a))" -v hz="$(getconf CLK_TCK)" -v s="$rest" 'BEGIN{printf "%.2f", 100 * d / hz / s}')"
for _ in $(seq 20); do
  for p in /health /api/v1/rooms /api/v1/threads /api/v1/needs /api/v1/seats /api/v1/projects; do
    curl -s -o /dev/null "http://127.0.0.1:$port$p"
  done
done
used_mb="$(rss)"
threads="$(ls "/proc/$pid/task" | wc -l)"

[ "$idle_mb" -le "$mem_mb" ] && ok "idle: ${idle_mb} MB, inside ${mem_mb} MB" || bad "idle: ${idle_mb} MB, over the ${mem_mb} MB budget"
[ "$used_mb" -le "$mem_mb" ] && ok "in use: ${used_mb} MB, inside ${mem_mb} MB" || bad "in use: ${used_mb} MB, over the ${mem_mb} MB budget"
awk -v a="$idle_pct" -v b="$cpu_pct" 'BEGIN{exit !(a <= b)}' && ok "idle CPU ${idle_pct}% of a core, inside ${cpu_pct}%" \
  || bad "idle CPU ${idle_pct}% of a core, over ${cpu_pct}%"
[ "$threads" -le 24 ] && ok "${threads} threads" || bad "${threads} threads: the scheduler cap did not hold"
exit "$fail"
