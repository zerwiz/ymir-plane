#!/usr/bin/env bash
# install.sh — build the plane's release, flip it in, and keep it running as a systemd user unit.
#
#   bin/plane/install.sh build                 build a release of HEAD into the releases folder (no flip)
#   bin/plane/install.sh install               build, flip `current`, render and enable the unit, (re)start, prove
#   bin/plane/install.sh flip <sha>            point `current` at an already built release and restart
#   bin/plane/install.sh status                the unit, the release it runs, and /health
#   bin/plane/install.sh measure               idle memory (unit and BEAM), release size, database size
#   bin/plane/install.sh uninstall             stop and disable the unit (releases and the database are kept)
#   bin/plane/install.sh runner [--plane URL]  this seat's runner only (no database), reaching the plane at URL
#                                              (default: the heart's tailnet name, port 3897, from the fleet registry),
#                                              with this seat's record-door token through the heart's ward (plan 259 §15.12)
#   bin/plane/install.sh runner-uninstall      stop and disable the runner unit
#
# Where things go (all overridable):
#   PLANE_HOME      ${XDG_DATA_HOME:-~/.local/share}/ymir-plane     releases/<sha>, current -> releases/<sha>
#   PLANE_ENV_FILE  ${XDG_CONFIG_HOME:-~/.config}/ymir-plane/plane.env   PLANE_DATABASE_URL, PLANE_PORT, ...
#   PLANE_UNIT_DIR  ${XDG_CONFIG_HOME:-~/.config}/systemd/user
#   PLANE_MEMORY_HIGH / PLANE_MEMORY_MAX   the unit's memory budget (default 384M / 512M)
#   PLANE_BUILD_JOBS                       schedulers for the build (default 4: a shared machine)
#
# The env file is created once with a local database URL and never overwritten. It holds no secret by default;
# if a password is ever added, the file is mode 0600 and lives outside every repository.
#
# Exit: 0 done · 1 a step failed · 2 usage.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PLANE_HOME="${PLANE_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/ymir-plane}"
PLANE_ENV_FILE="${PLANE_ENV_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/ymir-plane/plane.env}"
PLANE_UNIT_DIR="${PLANE_UNIT_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user}"
UNIT=ymir-plane.service

say() { printf 'plane: %s\n' "$*"; }
die() { printf 'plane: %s\n' "$*" >&2; exit 1; }

ensure_env() {
  [ -f "$PLANE_ENV_FILE" ] && return 0
  mkdir -p "$(dirname "$PLANE_ENV_FILE")"
  umask 077
  cat > "$PLANE_ENV_FILE" <<ENV
# The plane's environment (bin/plane/install.sh wrote it once; edit it here, it is never overwritten).
PLANE_DATABASE_URL=ecto://ymir_plane@localhost/ymir_plane
PLANE_PORT=3897
PLANE_BIND=127.0.0.1
# Two schedulers: the plane is mostly idle (measured 2026-12-11: 120 MB with these, 139 MB with one per core).
ELIXIR_ERL_OPTIONS=+S 2:2 +SDcpu 2:2 +SDio 4
ENV
  say "wrote $PLANE_ENV_FILE"
}

port() { awk -F= '/^PLANE_PORT=/{print $2}' "$PLANE_ENV_FILE" 2>/dev/null | tail -1; }

build() {
  local sha dest tmp
  sha="$(git -C "$ROOT" rev-parse --short=12 HEAD)"
  git -C "$ROOT" diff --quiet HEAD -- apps config mix.exs mix.lock rel || die "the tree has uncommitted changes; a release builds a commit"
  dest="$PLANE_HOME/releases/$sha"
  if [ -x "$dest/bin/ymir_plane" ]; then say "release $sha is already built"; printf '%s\n' "$sha" > "$PLANE_HOME/.last-build"; return 0; fi
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' RETURN
  git -C "$ROOT" archive HEAD | tar -x -C "$tmp"
  ( cd "$tmp"
    export MIX_ENV=prod ELIXIR_ERL_OPTIONS="+S ${PLANE_BUILD_JOBS:-4}"
    mix deps.get --only prod >/dev/null
    mix release --overwrite --quiet >/dev/null )
  mkdir -p "$PLANE_HOME/releases"
  cp -a "$tmp/_build/prod/rel/ymir_plane" "$dest"
  printf '%s\n' "$sha" > "$dest/REVISION"
  # The nightly dump runs from the release, never from a working tree (plan 413; the house's pinned-runtime law).
  install -m 0755 "$tmp/bin/plane/backup.sh" "$dest/bin/plane-backup.sh"
  printf '%s\n' "$sha" > "$PLANE_HOME/.last-build"
  say "built release $sha ($(du -sh "$dest" | cut -f1))"
}

render_unit() {
  mkdir -p "$PLANE_UNIT_DIR"
  sed -e "s|__ENV_FILE__|$PLANE_ENV_FILE|" \
      -e "s|__PLANE_HOME__|$PLANE_HOME|" \
      -e "s|__CURRENT__|$PLANE_HOME/current|g" \
      -e "s|__MEMORY_HIGH__|${PLANE_MEMORY_HIGH:-384M}|" \
      -e "s|__MEMORY_MAX__|${PLANE_MEMORY_MAX:-512M}|" \
      "$ROOT/deploy/ymir-plane.service.in" > "$PLANE_UNIT_DIR/$UNIT"
  systemctl --user daemon-reload
}

flip() {
  local sha="$1"
  [ -x "$PLANE_HOME/releases/$sha/bin/ymir_plane" ] || die "no built release $sha"
  ln -sfn "releases/$sha" "$PLANE_HOME/current.new" && mv -T "$PLANE_HOME/current.new" "$PLANE_HOME/current"
  say "current -> $sha"
}

prove() {
  local p i; p="$(port)"
  for i in $(seq 1 60); do
    if curl -fsS --max-time 2 "http://127.0.0.1:${p}/health" >/dev/null 2>&1; then
      say "health: $(curl -fsS --max-time 2 "http://127.0.0.1:${p}/health")"; return 0
    fi
    sleep 1
  done
  systemctl --user status "$UNIT" --no-pager | tail -20 >&2
  die "no /health answer on loopback port $p after 60 s"
}

# The heart's tailnet name from the fleet registry: the runner's road to the plane (never a public road, never a tunnel).
heart_url() {
  local reg="${YMIR_FLEET_REGISTRY:-${YMIR_HOME:-$HOME/Documents/ymirhome}/hodd/data/fleet.json}"
  python3 -I - "$reg" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
h = (d.get("hosts") or {}).get(d.get("heart") or "", {})
name = h.get("tailnet") or ""
print(f"http://{name}:3897" if name else "")
PY
}

runner_install() {
  local plane="" ymir="${PLANE_YMIR_RUNTIME:-$HOME/ymir-runtime}" env_file
  while [ $# -gt 0 ]; do case "$1" in --plane) plane="${2:-}"; shift 2 ;; *) shift ;; esac; done
  [ -n "$plane" ] || plane="$(heart_url)"
  [ -n "$plane" ] || die "no plane address: pass --plane URL (the fleet registry names no heart)"
  [ -f "$ymir/bin/ward/door_ward.py" ] || die "no Ymir runtime at $ymir (its door ward gives this seat's token)"
  python3 -I "$ymir/bin/ward/door_ward.py" emit >/dev/null 2>&1 || die "this seat holds no record-door token: bin/ward/door-token.sh issue <seat>"
  env_file="${XDG_CONFIG_HOME:-$HOME/.config}/ymir-plane/runner.env"
  mkdir -p "$(dirname "$env_file")"
  umask 077
  {
    printf '# The runner of this seat (bin/plane/install.sh runner wrote it; edit it here).\n'
    printf 'PLANE_URL=%s\n' "$plane"
    printf 'PLANE_STATE_DIR=%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/ymir-plane-runner"
    printf 'PLANE_OUTBOX_DIR=%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/ymir-plane-runner/outbox"
    # what this seat's harnesses need, carried over from the plane's own env file when it has one
    grep -E '^(PLANE_PI_BIN|PLANE_PATH|PLANE_CLAUDE_BIN|PLANE_RUNNER_MAX_LOAD|PLANE_RUNNER_MIN_FREE_MB|PLANE_RUNNER_SLOTS)=' "$PLANE_ENV_FILE" 2>/dev/null || true
  } > "$env_file"
  ensure_env; build; flip "$(cat "$PLANE_HOME/.last-build")"
  mkdir -p "$PLANE_UNIT_DIR"
  sed -e "s|__ENV_FILE__|$env_file|" -e "s|__CURRENT__|$PLANE_HOME/current|g" -e "s|__YMIR__|$ymir|g" \
      -e "s|__MEMORY_HIGH__|${PLANE_MEMORY_HIGH:-384M}|" -e "s|__MEMORY_MAX__|${PLANE_MEMORY_MAX:-512M}|" \
      "$ROOT/deploy/ymir-plane-runner.service.in" > "$PLANE_UNIT_DIR/ymir-plane-runner.service"
  systemctl --user daemon-reload
  systemctl --user enable ymir-plane-runner.service >/dev/null 2>&1
  systemctl --user restart ymir-plane-runner.service
  sleep 3
  say "runner: $(systemctl --user is-active ymir-plane-runner.service), reaching $plane"
}

case "${1:-}" in
  build) build ;;
  runner) shift; runner_install "$@" ;;
  runner-uninstall)
    systemctl --user disable --now ymir-plane-runner.service 2>/dev/null || true
    rm -f "$PLANE_UNIT_DIR/ymir-plane-runner.service"; systemctl --user daemon-reload
    say "runner unit removed" ;;
  install)
    ensure_env; build; flip "$(cat "$PLANE_HOME/.last-build")"; render_unit
    systemctl --user enable "$UNIT" >/dev/null 2>&1
    systemctl --user restart "$UNIT"; prove ;;
  flip) [ -n "${2:-}" ] || { echo "flip needs a release sha" >&2; exit 2; }
    flip "$2"; systemctl --user restart "$UNIT"; prove ;;
  status)
    systemctl --user is-enabled "$UNIT" 2>/dev/null | sed 's/^/enabled: /' || true
    systemctl --user is-active "$UNIT" 2>/dev/null | sed 's/^/active:  /' || true
    printf 'release: %s\n' "$(readlink "$PLANE_HOME/current" 2>/dev/null || echo none)"
    curl -fsS --max-time 2 "http://127.0.0.1:$(port)/health" && echo || echo "health: no answer" ;;
  measure)
    pid="$(systemctl --user show -p MainPID --value "$UNIT")"
    [ -n "$pid" ] && [ "$pid" != 0 ] || die "the unit is not running"
    printf 'unit_memory_current_mb: %s\n' "$(( $(systemctl --user show -p MemoryCurrent --value "$UNIT") / 1048576 ))"
    printf 'beam_rss_mb: %s\n' "$(( $(ps -o rss= -p "$pid") / 1024 ))"
    printf 'release_disk_mb: %s\n' "$(du -sm "$PLANE_HOME/current/" | cut -f1)"
    url="$(awk -F= '/^PLANE_DATABASE_URL=/{print $2}' "$PLANE_ENV_FILE")"; db="${url##*/}"
    printf 'database_mb: %s\n' "$(psql "${url/ecto:/postgresql:}" -Atc "select pg_database_size('$db')/1048576" 2>/dev/null || echo unread)" ;;
  uninstall)
    systemctl --user disable --now "$UNIT" 2>/dev/null || true
    rm -f "$PLANE_UNIT_DIR/$UNIT"; systemctl --user daemon-reload
    say "unit removed; releases in $PLANE_HOME and the database are kept" ;;
  *) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
