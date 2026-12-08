#!/usr/bin/env bash
# Install or update rex-markdown into Rex's plugin directory and print the init.lua lines to add.
# rex-markdown never edits init.lua: add the printed snippet yourself. Re-running updates the checkout.
#   bash install.sh              # latest release tag (else the default branch)
#   REF=v0.1.0 bash install.sh   # a specific tag/branch/commit
# Env: REX_CONFIG_DIR (default ~/.config/rex), REPO_URL (default the GitHub repo), REF.
set -euo pipefail

case "${1:-}" in
  -h|--help) sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac

REPO_URL="${REPO_URL:-https://github.com/andrew-bierman/rex-markdown}"
CONFIG_DIR="${REX_CONFIG_DIR:-$HOME/.config/rex}"
PLUGIN_DIR="$CONFIG_DIR/plugins/rex-markdown"

command -v git >/dev/null || { echo "git is required" >&2; exit 1; }

mkdir -p "$CONFIG_DIR/plugins"
if [ -d "$PLUGIN_DIR/.git" ]; then
  git -C "$PLUGIN_DIR" fetch -q --tags origin
else
  git clone -q "$REPO_URL" "$PLUGIN_DIR"
fi

REF="${REF:-$(git -C "$PLUGIN_DIR" -c versionsort.suffix=- tag --list 'v*' --sort=-v:refname | head -n1)}"
[ -n "$REF" ] || REF="$(git -C "$PLUGIN_DIR" symbolic-ref --short -q refs/remotes/origin/HEAD | sed 's#^origin/##')"
# Branch names resolve to the remote tip so a re-run updates; tags and commits resolve as given.
if git -C "$PLUGIN_DIR" rev-parse -q --verify "refs/remotes/origin/$REF" >/dev/null; then
  TARGET="origin/$REF"
else
  TARGET="$REF"
fi
git -C "$PLUGIN_DIR" -c advice.detachedHead=false checkout -q "$TARGET"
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
