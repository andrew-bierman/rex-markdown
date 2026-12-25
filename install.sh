#!/usr/bin/env bash
# Install or update rex-markdown into Rex's plugin directory and print the init.lua lines to add.
# rex-markdown never edits init.lua: add the printed snippet yourself. Re-running updates the checkout.
set -euo pipefail

# Everything lives in main, called on the last line, so a truncated `curl | bash` runs nothing.
main() {
  case "${1:-}" in
    -h|--help)
      cat <<'USAGE'
Install or update rex-markdown into Rex's plugin directory and print the init.lua lines to add.
rex-markdown never edits init.lua: add the printed snippet yourself. Re-running updates the checkout.
  bash install.sh              # latest release tag (else the default branch)
  REF=v0.1.0 bash install.sh   # a specific tag/branch/commit
Env: REX_CONFIG_DIR (default ~/.config/rex), REPO_URL (default the GitHub repo), REF.
USAGE
      return 0 ;;
  esac

  local REPO_URL="${REPO_URL:-https://github.com/andrew-bierman/rex-markdown}"
  local CONFIG_DIR="${REX_CONFIG_DIR:-$HOME/.config/rex}"
  local PLUGIN_DIR="$CONFIG_DIR/plugins/rex-markdown"
  local TARGET tool

  command -v git >/dev/null || { echo "git is required" >&2; return 1; }

  mkdir -p "$CONFIG_DIR/plugins"
  if [ -d "$PLUGIN_DIR/.git" ]; then
    git -C "$PLUGIN_DIR" fetch -q --tags --force origin
  else
    git clone -q "$REPO_URL" "$PLUGIN_DIR"
  fi

  REF="${REF:-$(git -C "$PLUGIN_DIR" -c versionsort.suffix=- tag --list 'v*' --sort=-v:refname 2>/dev/null | grep -E '^v[0-9]+(\.[0-9]+)*$' | head -n1 || true)}"
  [ -n "$REF" ] || REF="$(git -C "$PLUGIN_DIR" symbolic-ref --short -q refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)"
  [ -n "$REF" ] || { echo "could not determine a ref to install in $PLUGIN_DIR; set REF=<tag|branch|commit>" >&2; return 1; }
  # Branch names resolve to the remote tip so a re-run updates; tags and commits resolve as given.
  if git -C "$PLUGIN_DIR" rev-parse -q --verify "refs/remotes/origin/$REF" >/dev/null; then
    TARGET="origin/$REF"
  else
    TARGET="$REF"
  fi
  if ! git -C "$PLUGIN_DIR" -c advice.detachedHead=false checkout -q "$TARGET"; then
    echo "could not check out $TARGET in $PLUGIN_DIR; commit or discard local changes there (or check the ref) and re-run" >&2
    return 1
  fi
  echo "==> installed rex-markdown $REF ($(git -C "$PLUGIN_DIR" rev-parse --short HEAD)) in $PLUGIN_DIR"

  for tool in rg glow watchexec; do
    command -v "$tool" >/dev/null || echo "note: $tool not on PATH (optional; see the README Install section)" >&2
  done

  cat <<LUA
==> Add this to $CONFIG_DIR/init.lua (this installer does not edit it):

local REX_MARKDOWN = "$PLUGIN_DIR"
package.path = REX_MARKDOWN .. "/lua/?.lua;" .. REX_MARKDOWN .. "/lua/?/init.lua;" .. package.path
require("rex-markdown").setup{}

LUA

  if command -v rex >/dev/null && [ "$CONFIG_DIR" = "$HOME/.config/rex" ] && grep -qs 'rex-markdown' "$CONFIG_DIR/init.lua"; then
    echo "==> rex config check"; rex config check >/dev/null && echo "    ok."
  fi
  echo "==> Next: rex config reload"
}

main "$@"
