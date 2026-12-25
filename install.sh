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
Env: REX_CONFIG_DIR (default ${XDG_CONFIG_HOME:-~/.config}/rex), REPO_URL (default the GitHub repo), REF.
USAGE
      return 0 ;;
  esac

  local WANT_URL="${REPO_URL:-}"
  local REPO_URL="${REPO_URL:-https://github.com/andrew-bierman/rex-markdown}"
  # Rex reads init.lua from here (Rex docs, Configuration File), honouring XDG_CONFIG_HOME.
  local DEFAULT_DIR="${XDG_CONFIG_HOME:-${HOME:-}/.config}/rex"
  local CONFIG_DIR="${REX_CONFIG_DIR:-$DEFAULT_DIR}"
  local PLUGIN_DIR TARGET tool origin unsaved lua_dir

  command -v git >/dev/null || { echo "git is required" >&2; return 1; }

  mkdir -p "$CONFIG_DIR/plugins"
  # The printed snippet must not depend on the directory this ran from.
  CONFIG_DIR=$(CDPATH='' cd -- "$CONFIG_DIR" && pwd)
  PLUGIN_DIR="$CONFIG_DIR/plugins/rex-markdown"
  if [ -d "$PLUGIN_DIR/.git" ]; then
    origin=$(git -C "$PLUGIN_DIR" config --get remote.origin.url || true)
    if [ -n "$WANT_URL" ] && [ "$WANT_URL" != "$origin" ]; then
      echo "$PLUGIN_DIR was installed from ${origin:-an unknown origin}, not REPO_URL=$WANT_URL; run git -C \"$PLUGIN_DIR\" remote set-url origin \"$WANT_URL\" first" >&2
      return 1
    fi
    # The checkout is detached, so a commit made on it would be unreachable once HEAD moves. Checked
    # before the fetch, which may move a tag that HEAD was reachable from.
    unsaved=$(git -C "$PLUGIN_DIR" rev-list -n1 HEAD --not --branches --tags --remotes)
    if [ -n "$unsaved" ]; then
      unsaved="local-$(git -C "$PLUGIN_DIR" rev-parse --short HEAD)"
      git -C "$PLUGIN_DIR" branch "$unsaved" HEAD
      echo "note: kept your local commits in $PLUGIN_DIR on branch $unsaved; the installed version does not include them" >&2
    fi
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

  lua_dir=$(printf '%s' "$PLUGIN_DIR" | sed 's/[\\"]/\\&/g')
  cat <<LUA
==> Add this to $CONFIG_DIR/init.lua (this installer does not edit it):

local REX_MARKDOWN = "$lua_dir"
package.path = REX_MARKDOWN .. "/lua/?.lua;" .. REX_MARKDOWN .. "/lua/?/init.lua;" .. package.path
require("rex-markdown").setup{}

LUA

  if command -v rex >/dev/null && [ "$CONFIG_DIR" = "$DEFAULT_DIR" ] && grep -qs 'rex-markdown' "$CONFIG_DIR/init.lua"; then
    echo "==> rex config check";
    if rex config check >/dev/null; then echo "    ok."; else echo "    failed; run rex config check for details." >&2; fi
  fi
  echo "==> Next: rex config reload"
}

main "$@"
