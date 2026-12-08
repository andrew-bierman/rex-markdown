#!/usr/bin/env bash
# install.sh test: fresh install into a throwaway config dir, twice, init.lua untouched. Needs only git.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BASE="${TMPDIR:-$HOME/.cache/rex-markdown/tmp}"
mkdir -p "$BASE"
CFG=$(mktemp -d "$BASE/install.XXXXXX")
trap 'rm -rf "$CFG"' EXIT
fail() { echo "install.sh test: $*" >&2; exit 1; }

printf -- '-- user line\n' > "$CFG/init.lua"
before=$(cksum < "$CFG/init.lua")
REF_SHA=$(git -C "$ROOT" rev-parse HEAD)
for _ in 1 2; do
  out=$(REX_CONFIG_DIR="$CFG" REPO_URL="$ROOT" REF="$REF_SHA" bash "$ROOT/install.sh")
done
[ -f "$CFG/plugins/rex-markdown/lua/rex-markdown/init.lua" ] || fail "plugin not cloned"
[ "$(git -C "$CFG/plugins/rex-markdown" rev-parse HEAD)" = "$REF_SHA" ] || fail "wrong ref checked out"
[ "$(cksum < "$CFG/init.lua")" = "$before" ] || fail "init.lua was modified"
case "$out" in *'require("rex-markdown").setup{}'*"rex config reload"*) ;; *) fail "snippet or next step not printed" ;; esac
bash "$ROOT/install.sh" --help | grep -q 'REX_CONFIG_DIR' || fail "--help missing"
echo "INSTALL_SH_OK"
