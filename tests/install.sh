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

# (a) REF unset: a newer upstream tag between runs moves HEAD.
UP="$CFG/upstream"; CFG2="$CFG/cfg2"; mkdir -p "$CFG2"
git clone -q "$ROOT" "$UP"
for t in $(git -C "$UP" tag -l); do git -C "$UP" tag -d "$t" >/dev/null; done
git -C "$UP" -c user.name=t -c user.email=t@example.com tag -f v0.1.0 HEAD
REPO_URL="$UP" REX_CONFIG_DIR="$CFG2" bash "$ROOT/install.sh" >/dev/null
P2="$CFG2/plugins/rex-markdown"
[ "$(git -C "$P2" describe --tags --exact-match HEAD)" = "v0.1.0" ] || fail "expected v0.1.0 first"
git -C "$UP" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "demo release"
git -C "$UP" tag v9.9.9
REPO_URL="$UP" REX_CONFIG_DIR="$CFG2" bash "$ROOT/install.sh" >/dev/null
[ "$(git -C "$P2" describe --tags --exact-match HEAD)" = "v9.9.9" ] || fail "HEAD did not move to the newer tag"

# A prerelease is not the latest release, and a tag moved upstream must not break updates.
git -C "$UP" tag v11.0.0-rc.1
git -C "$UP" tag -f v0.1.0 HEAD >/dev/null
REPO_URL="$UP" REX_CONFIG_DIR="$CFG2" bash "$ROOT/install.sh" >/dev/null || fail "a moved tag broke the update"
git -C "$P2" tag --points-at HEAD | grep -qx v9.9.9 || fail "a prerelease was installed as the latest release"

# (b) piped into bash, as curl | bash does.
CFG3="$CFG/cfg3"
REPO_URL="$UP" REX_CONFIG_DIR="$CFG3" bash < "$ROOT/install.sh" >/dev/null || fail "piped run failed"
[ -f "$CFG3/plugins/rex-markdown/lua/rex-markdown/init.lua" ] || fail "piped run did not install"
bash -s -- --help < "$ROOT/install.sh" | grep -q REX_CONFIG_DIR || fail "piped --help failed"

# (c) dirty checkout: clear error, non-zero exit, local change kept.
echo upstream >> "$UP/README.md"
git -C "$UP" -c user.name=t -c user.email=t@example.com commit -qam "demo change"
git -C "$UP" tag v10.0.0
f="$P2/README.md"; echo "local edit" >> "$f"
rc=0; err=$(REPO_URL="$UP" REX_CONFIG_DIR="$CFG2" bash "$ROOT/install.sh" 2>&1 >/dev/null) || rc=$?
[ "$rc" -ne 0 ] || fail "dirty checkout should exit non-zero"
case "$err" in *"$P2"*"local changes"*) ;; *) fail "dirty checkout error unclear: $err" ;; esac
grep -q '^local edit$' "$f" || fail "local change was lost"

# (d) committing that change, as the error advises, must leave the commit reachable after the update.
git -C "$P2" -c user.name=t -c user.email=t@example.com commit -qam "local commit"
mine=$(git -C "$P2" rev-parse HEAD)
REPO_URL="$UP" REX_CONFIG_DIR="$CFG2" bash "$ROOT/install.sh" >/dev/null 2>&1 || fail "update after a local commit failed"
[ "$(git -C "$P2" describe --tags --exact-match HEAD)" = "v10.0.0" ] || fail "update after a local commit did not move HEAD"
[ -n "$(git -C "$P2" for-each-ref --contains "$mine")" ] || fail "the local commit is no longer reachable"

# (e) a different REPO_URL must not silently reinstall from the old origin.
rc=0; err=$(REPO_URL="$ROOT" REX_CONFIG_DIR="$CFG2" bash "$ROOT/install.sh" 2>&1 >/dev/null) || rc=$?
[ "$rc" -ne 0 ] || fail "a changed REPO_URL was ignored"
case "$err" in *"$UP"*"$ROOT"*) ;; *) fail "REPO_URL mismatch error unclear: $err" ;; esac

# (f) XDG_CONFIG_HOME is where Rex reads init.lua.
out=$(XDG_CONFIG_HOME="$CFG/xdg" REX_CONFIG_DIR='' REPO_URL="$UP" bash "$ROOT/install.sh")
[ -d "$CFG/xdg/rex/plugins/rex-markdown/.git" ] || fail "XDG_CONFIG_HOME ignored"
case "$out" in *"$CFG/xdg/rex/init.lua"*) ;; *) fail "snippet names the wrong init.lua" ;; esac

# (g) a relative directory with a quote in its name still prints a snippet that loads from anywhere.
snippet=$(cd "$CFG" && REX_CONFIG_DIR='re"l' REPO_URL="$UP" bash "$ROOT/install.sh" 2>/dev/null | grep '^local REX_MARKDOWN')
[ "$snippet" = "local REX_MARKDOWN = \"$CFG/re\\\"l/plugins/rex-markdown\"" ] || fail "unusable snippet: $snippet"
echo "INSTALL_SH_OK"
