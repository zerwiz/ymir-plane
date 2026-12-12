#!/usr/bin/env bash
# install.sh — build this release in place (the app contract; Ymir's bin/apps/apps.sh runs it).
#
#   ./install.sh          fetch the packages from the lock file and compile every app of the umbrella
#   ./install.sh --check  change nothing; exit 1 naming what is not right
#
# What it makes ready: the canary (`mix canary` in apps/canary, which Ymir's bin/canary/canary.sh runs) and the
# plane's sources. The plane's own service is built and seated by bin/plane/install.sh, on the seats that hold it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"
case "$HERE" in */ymir-runtime/apps/*|*/ymir/apps/*)
  printf 'error: refusing to build inside a Ymir tree (%s) — an installed app has its own home\n' "$HERE" >&2; exit 1 ;;
esac

# Ymir's toolchain first (bin/engine/elixir_ensure.py puts Elixir there), then the user's own.
tools="${YMIR_TOOLCHAIN_DIR:-$HOME/.local/share/ymir/toolchain}"
for d in "$tools/elixir/bin" "$tools/otp/bin"; do [ -d "$d" ] && PATH="$d:$PATH"; done
export PATH

if [ "${1-}" = --check ]; then
  bad=0
  command -v mix >/dev/null 2>&1 || { printf 'error: no Elixir on this seat (Ymir: python3 bin/engine/elixir_ensure.py ensure)\n' >&2; bad=1; }
  [ -f apps/canary/mix.exs ] || { printf 'error: apps/canary is missing\n' >&2; bad=1; }
  [ -d deps/oban ] || { printf 'error: the packages are not fetched — run ./install.sh\n' >&2; bad=1; }
  [ -d _build/dev/lib/canary/ebin ] || { printf 'error: the canary is not compiled — run ./install.sh\n' >&2; bad=1; }
  [ "$bad" = 0 ] && printf 'ymir-plane: ready (canary compiled, plane sources in place)\n'
  exit "$bad"
fi

command -v mix >/dev/null 2>&1 || { printf 'error: no Elixir on this seat (Ymir: python3 bin/engine/elixir_ensure.py ensure)\n' >&2; exit 1; }
export ELIXIR_ERL_OPTIONS="${ELIXIR_ERL_OPTIONS:-+S 2}"
mix local.hex --force --if-missing >/dev/null
mix deps.get >/dev/null
mix compile >/dev/null
# A developer's clone gets the gates on every commit; an installed release is not a place to commit.
if git -C "$HERE" rev-parse --git-dir >/dev/null 2>&1 && [ -z "${YMIR_APP_RELEASE:-}" ]; then
  bash bin/gates/install-hooks.sh >/dev/null 2>&1 || true
fi
printf 'ymir-plane: built — the canary runs as `mix canary` in apps/canary; bin/plane/install.sh seats the plane\n'
