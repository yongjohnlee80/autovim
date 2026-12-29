#!/usr/bin/env bash
# tests/run-startup-update.sh — sandbox + pinned-source runner for
# tests/startup-update.lua (the family runner contract's sentinel gate).
#
# Why a dedicated runner: the suite installs and updates a plugin with the
# REAL lazy.nvim, at the revision lazy-lock.json records (parsed below, no
# hardcode drift), inside a fully sandboxed XDG environment: the developer's
# config, plugin folder and state are never read or written. The plugin it
# updates is a git repository the suite makes in the sandbox; no network is
# used but for cloning lazy.nvim itself when no local checkout has the pin.
#
# Steps:
#   1. create the sandbox tempdir; set all four XDG roots + NVIM_LOG_FILE
#   2. read the lazy.nvim pin out of lazy-lock.json (single source of truth)
#   3. clone lazy.nvim from a local checkout that has the pinned commit, else
#      from GitHub; check the pinned commit out
#   4. run the suite via `nvim --headless -u NONE -l`, gate on the summary
#      sentinel, propagate the exit code
set -euo pipefail
cd "$(dirname "$0")/.." || exit 1

suite="tests/startup-update.lua"

pin_json="$(grep -o '"lazy.nvim": { "branch": "[^"]*", "commit": "[^"]*"' lazy-lock.json)"
pin_commit="$(printf '%s' "$pin_json" | grep -oE 'commit": "[a-f0-9]+' | grep -oE '[a-f0-9]{7,}$')"
if [ -z "$pin_commit" ]; then
  echo "run-startup-update: could not parse the lazy.nvim pin from lazy-lock.json" >&2
  exit 1
fi

# The source of the clone is found BEFORE the XDG roots move: a developer's
# own lazy.nvim, read and never written.
local_checkout="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy/lazy.nvim"

sandbox="$(mktemp -d /tmp/autovim-startup-update.XXXXXX)"
mkdir -p "$sandbox"/{config,data,state,cache}
export AUTOVIM_TEST_SANDBOX="$sandbox"
export AUTOVIM_LAZY_SOURCE="$sandbox/lazy.nvim"
export XDG_CONFIG_HOME="$sandbox/config"
export XDG_DATA_HOME="$sandbox/data"
export XDG_STATE_HOME="$sandbox/state"
export XDG_CACHE_HOME="$sandbox/cache"
export NVIM_LOG_FILE="$sandbox/nvim.log"
# The fixture repositories are made by git, which must not read the
# developer's own configuration (a signing key, a template, a hook).
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null
unset NVIM NVIM_LISTEN_ADDRESS AUTOVIM_NO_STARTUP_UPDATE AUTOVIM_STARTUP_UPDATE_CHILD

if [ -d "$local_checkout/.git" ] && git -C "$local_checkout" cat-file -e "$pin_commit^{commit}" 2>/dev/null; then
  git clone --quiet --no-hardlinks "$local_checkout" "$AUTOVIM_LAZY_SOURCE"
else
  # Full clone (NOT --depth 1): the pinned commit may be behind the tip.
  git clone --quiet https://github.com/folke/lazy.nvim.git "$AUTOVIM_LAZY_SOURCE"
fi
git -C "$AUTOVIM_LAZY_SOURCE" checkout --quiet --detach "$pin_commit"

printf 'sandbox: %s\nlazy.nvim pin: %s\n' "$sandbox" "$pin_commit"

out="$(nvim --headless -u NONE -l "$suite" 2>&1)" || rc=$?
rc=${rc:-0}
printf '%s\n' "$out"

summary="$(printf '%s\n' "$out" | grep -oE "[0-9]+ passed, [0-9]+ failed" | tail -1 || true)"
if [ -z "$summary" ]; then
  echo "run-startup-update: NO SUMMARY — suite aborted mid-run" >&2
  exit 1
fi
echo "run-startup-update: $summary (exit=$rc)"
if [ "$rc" -ne 0 ]; then
  exit "$rc"
fi
rm -rf "$sandbox"
exit 0
