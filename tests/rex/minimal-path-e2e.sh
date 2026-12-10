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
if echo "$out" | grep -q "actions: 4"; then
  ok "rex config check registers 4 actions"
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

# 4. md_paste with explicit text=
PASTE_DIR="$HOME/.cache/rex-markdown/pastes"
before_blocks=$(rex block ls -s "$SESSION" -q | wc -l)
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_paste "text=# Pasted Heading" 2>"$SCRATCH/err.log") &&
   paste_path=$(echo "$out" | jq -er '.path') &&
   paste_block=$(echo "$out" | jq -er '.block_id') &&
   [[ "$paste_path" == "$PASTE_DIR"/paste-*.md ]] &&
   [[ -f "$paste_path" ]] &&
   grep -qF "# Pasted Heading" "$paste_path" &&
   [[ "$(echo "$out" | jq -r '.reload')" == "false" ]] &&
   [[ "$(rex block ls -s "$SESSION" -q | wc -l)" -eq $((before_blocks + 1)) ]]; then
  ok "md_paste text= wrote to ~/.cache/rex-markdown/pastes and opened split (block=$paste_block)"
else
  bad "md_paste text= under minimal PATH" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

# 5. md_reopen after md_paste reopens the pasted file
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_reopen 2>"$SCRATCH/err.log") &&
   echo "$out" | jq -e --arg p "${paste_path:-}" '.block_id and .path == $p' >/dev/null 2>&1; then
  ok "md_reopen reopened the last md_paste file"
else
  bad "md_reopen after md_paste" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

# 6. md_paste clipboard read (deterministic stub pbpaste in path_search)
CLIP_STUBS="$SCRATCH/clip-stubs"
mkdir -p "$CLIP_STUBS"
cat > "$CLIP_STUBS/pbpaste" <<'SH'
#!/bin/sh
printf '# From Stub Clipboard\n\nclipboard body\n'
SH
chmod +x "$CLIP_STUBS/pbpaste"

INIT_CLIP="$SCRATCH/init-clip.lua"
cat > "$INIT_CLIP" <<EOF
package.path = "$REPO/lua/?.lua;$REPO/lua/?/init.lua;" .. package.path
require("rex-markdown").setup{ path_search = { "$CLIP_STUBS" } }
EOF

before_blocks=$(rex block ls -s "$SESSION" -q | wc -l)
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT_CLIP" --action md_paste 2>"$SCRATCH/err.log") &&
   clip_path=$(echo "$out" | jq -er '.path') &&
   [[ "$clip_path" == "$PASTE_DIR"/paste-*.md ]] &&
   grep -qF "# From Stub Clipboard" "$clip_path" &&
   [[ "$(echo "$out" | jq -r '.source')" == "clipboard:pbpaste" ]] &&
   [[ "$(echo "$out" | jq -r '.reload')" == "false" ]] &&
   [[ "$(rex block ls -s "$SESSION" -q | wc -l)" -eq $((before_blocks + 1)) ]]; then
  ok "md_paste read clipboard via pbpaste and opened split without watchexec"
else
  bad "md_paste clipboard read" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

# 7. md_paste empty clipboard: cancelled prompt opens nothing; fallback prompt renders text
EMPTY_STUBS="$SCRATCH/empty-clip-stubs"
mkdir -p "$EMPTY_STUBS"
cat > "$EMPTY_STUBS/pbpaste" <<'SH'
#!/bin/sh
exit 0
SH
chmod +x "$EMPTY_STUBS/pbpaste"

INIT_EMPTY_CANCEL="$SCRATCH/init-empty-cancel.lua"
cat > "$INIT_EMPTY_CANCEL" <<EOF
package.path = "$REPO/lua/?.lua;$REPO/lua/?/init.lua;" .. package.path
rex.ui.input = function(spec)
  return nil, "cancelled"
end
require("rex-markdown").setup{ path_search = { "$EMPTY_STUBS" } }
EOF

before_blocks=$(rex block ls -s "$SESSION" -q | wc -l)
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT_EMPTY_CANCEL" --action md_paste 2>"$SCRATCH/err.log") &&
   echo "$out" | jq -e '.cancelled == true and (.notice | contains("clipboard is empty"))' >/dev/null 2>&1 &&
   [[ "$(rex block ls -s "$SESSION" -q | wc -l)" -eq "$before_blocks" ]]; then
  ok "md_paste empty clipboard + cancelled prompt opens no split and returns clear notice"
else
  bad "md_paste empty clipboard cancel" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

INIT_EMPTY_FALLBACK="$SCRATCH/init-empty-fallback.lua"
cat > "$INIT_EMPTY_FALLBACK" <<EOF
package.path = "$REPO/lua/?.lua;$REPO/lua/?/init.lua;" .. package.path
rex.ui.input = function(spec)
  return "# Fallback Prompt Markdown"
end
require("rex-markdown").setup{ path_search = { "$EMPTY_STUBS" } }
EOF

before_blocks=$(rex block ls -s "$SESSION" -q | wc -l)
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT_EMPTY_FALLBACK" --action md_paste 2>"$SCRATCH/err.log") &&
   fb_path=$(echo "$out" | jq -er '.path') &&
   grep -qF "# Fallback Prompt Markdown" "$fb_path" &&
   [[ "$(echo "$out" | jq -r '.source')" == "prompt" ]] &&
   [[ "$(rex block ls -s "$SESSION" -q | wc -l)" -eq $((before_blocks + 1)) ]]; then
  ok "md_paste empty clipboard falls back cleanly to rex.ui.input and opens split"
else
  bad "md_paste empty clipboard fallback" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

rex session kill "$SESSION" >/dev/null 2>&1 && SESSION=""
echo
echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
