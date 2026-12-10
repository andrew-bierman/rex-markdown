#!/usr/bin/env bash
# Isolated real-Rex E2E test under minimal launchd PATH=/usr/bin:/bin.
# Verifies md_open, md_pick, and md_reopen against a disposable Rex server whose
# own PATH is /usr/bin:/bin (matching Rex Server.app on macOS).
set -euo pipefail

if [[ ${1:-} != --fixture ]]; then
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  exec env REX_SERVER_MINIMAL_PATH=1 python3 -I "$here/../isolated-rex.py" bash "$here/minimal-path-e2e.sh" --fixture "$@"
fi
if [[ ${REX_TEST_SOCKET:-} != "$HOME/rex.sock" || ! -S "$HOME/rex.sock" ||
      $(command -v rex) != "$HOME/bin/rex" ]]; then
  echo "Missing isolated Rex fixture" >&2
  exit 2
fi
shift

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SCRATCH="$HOME/.cache/rex-markdown/minpath"
mkdir -p "$SCRATCH/docs"

# If rg is available on the host outside /usr/bin:/bin and not in /opt/homebrew/bin,
# symlink it into $HOME/.local/bin so minimal-PATH probing finds it deterministically.
if [[ ! -x /opt/homebrew/bin/rg && ! -x /usr/local/bin/rg && ! -x /usr/bin/rg ]]; then
  if RG_BIN=$(command -v rg 2>/dev/null); then
    mkdir -p "$HOME/.local/bin"
    ln -sf "$RG_BIN" "$HOME/.local/bin/rg"
  fi
fi

pass=0
fail=0
ok()  { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [[ -n ${2:-} ]] && printf '     %s\n' "$2"; }

SESSION=""
cleanup() {
  [[ -n $SESSION ]] && rex session kill "$SESSION" >/dev/null 2>&1 || true
}
trap cleanup EXIT

SAMPLE="$(cd "$SCRATCH/docs" && pwd -P)/README.md"
printf '# Minimal PATH E2E\n\nhello minimal path\n' > "$SAMPLE"

INIT="$SCRATCH/init.lua"
cat > "$INIT" <<EOF
package.path = "$REPO/lua/?.lua;$REPO/lua/?/init.lua;" .. package.path
rex.ui.pick = function(spec)
  return spec.items and spec.items[1] and spec.items[1].id
end
require("rex-markdown").setup{ auto_reload = false }
EOF

out=$(rex config check "$INIT" 2>&1)
if echo "$out" | grep -q "actions: 3"; then
  ok "rex config check registers 3 actions"
else
  bad "rex config check" "$out"
fi

SESSION=$(rex session new "rex-md-minpath" -c "$SCRATCH/docs" --shell=none --keep-open --json -- /bin/sleep 120 | jq -er '.session_id')
BLOCK=$(rex block ls -s "$SESSION" -q --short=false | head -n 1)

# 1. md_open
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_open "path=$SAMPLE" 2>"$SCRATCH/err.log") &&
   echo "$out" | jq -e '.block_id and .path' >/dev/null 2>&1; then
  renderer=$(echo "$out" | jq -er '.renderer')
  if [[ -x /opt/homebrew/bin/glow && "$renderer" != "glow" ]]; then
    bad "md_open under minimal PATH should find /opt/homebrew/bin/glow, got $renderer" "$out"
  else
    ok "md_open succeeded under PATH=/usr/bin:/bin (renderer=$renderer)"
  fi
else
  bad "md_open under minimal PATH" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

# 2. md_pick
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_pick 2>"$SCRATCH/err.log") &&
   echo "$out" | jq -e --arg p "$SAMPLE" '.block_id and .path == $p' >/dev/null 2>&1; then
  ok "md_pick found rg and opened README.md under PATH=/usr/bin:/bin"
else
  bad "md_pick under minimal PATH" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

# 3. md_reopen
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_reopen 2>"$SCRATCH/err.log") &&
   echo "$out" | jq -e --arg p "$SAMPLE" '.block_id and .path == $p' >/dev/null 2>&1; then
  ok "md_reopen reopened README.md under PATH=/usr/bin:/bin"
else
  bad "md_reopen under minimal PATH" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

rex session kill "$SESSION" >/dev/null 2>&1 && SESSION=""
echo
echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
