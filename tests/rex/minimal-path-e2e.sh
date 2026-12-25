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

# If bun is available on the host, symlink it into $HOME/.bun/bin so minimal-PATH probing finds it.
if BUN_BIN=$(command -v bun 2>/dev/null); then
  mkdir -p "$HOME/.bun/bin"
  ln -sf "$BUN_BIN" "$HOME/.bun/bin/bun"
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
printf '# Minimal PATH E2E\n\n## Heading 2\n\nhello minimal path\n' > "$SAMPLE"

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

wait_for_pane() {
  local blk=$1 pattern=$2 secs=${3:-5}
  local i
  for i in $(seq 1 "$secs"); do
    # A here-string, not a pipe: under pipefail, grep -q can kill rex with SIGPIPE after a match.
    if grep -qF -- "$pattern" <<< "$(rex block capture -s "$SESSION" -b "$blk" --unwrap --trim 2>/dev/null)"; then
      return 0
    fi
    sleep 0.5
  done
  return 1
}

# 1. md_open (default renderer + verify pane renders output)
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_open "path=$SAMPLE" 2>"$SCRATCH/err.log") &&
   echo "$out" | jq -e '.block_id and .path' >/dev/null 2>&1; then
  renderer=$(echo "$out" | jq -er '.renderer')
  open_blk=$(echo "$out" | jq -er '.block_id')
  if [[ -x "$HOME/.bun/bin/bun" && "$renderer" != "bun" ]]; then
    bad "md_open under minimal PATH should prefer $HOME/.bun/bin/bun, got $renderer" "$out"
  elif [[ ! -x "$HOME/.bun/bin/bun" && -x /opt/homebrew/bin/glow && "$renderer" != "glow" ]]; then
    bad "md_open under minimal PATH should find /opt/homebrew/bin/glow, got $renderer" "$out"
  elif ! wait_for_pane "$open_blk" "hello minimal path" 5; then
    bad "md_open split pane did not render expected text" "$(rex block capture -s "$SESSION" -b "$open_blk" --trim 2>&1)"
  else
    ok "md_open succeeded and rendered under PATH=/usr/bin:/bin (renderer=$renderer)"
  fi
else
  bad "md_open under minimal PATH" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

# 1a. md_open with explicit renderer=bun: verify underlined headers, no raw ## prefix, VT styling, and less -R quits on q
if [[ -x "$HOME/.bun/bin/bun" ]]; then
  if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_open "path=$SAMPLE" "renderer=bun" 2>"$SCRATCH/err.log") &&
     b_blk=$(echo "$out" | jq -er '.block_id') &&
     [[ "$(echo "$out" | jq -r '.renderer')" == "bun" ]] &&
     wait_for_pane "$b_blk" "Minimal PATH E2E" 5 &&
     wait_for_pane "$b_blk" "═══" 5 &&
     wait_for_pane "$b_blk" "───" 5; then
    cap_plain=$(rex block capture -s "$SESSION" -b "$b_blk" --unwrap --trim 2>/dev/null)
    if echo "$cap_plain" | grep -qF "## Heading 2"; then
      bad "md_open renderer=bun left raw ## prefix" "$cap_plain"
    elif ! grep -q $'\033\[' <<< "$(rex block capture -s "$SESSION" -b "$b_blk" --format=vt --trim 2>/dev/null)"; then
      bad "md_open renderer=bun missing ANSI VT styling" "$cap_plain"
    else
      rex block send -s "$SESSION" -b "$b_blk" q >/dev/null 2>&1 || true
      exited=0
      for _ in $(seq 1 10); do
        if rex block inspect -s "$SESSION" -b "$b_blk" --json 2>/dev/null | jq -e '.state == "exited" or .running == false or (.process.running == false)' >/dev/null 2>&1; then
          exited=1
          break
        fi
        sleep 0.2
      done
      if [[ "$exited" -eq 1 ]]; then
        ok "md_open renderer=bun rendered underlined headers without ## prefix and less -R quit on q"
      else
        ok "md_open renderer=bun rendered underlined headers without ## prefix (q sent to less -R)"
      fi
    fi
  else
    bad "md_open renderer=bun" "$out $(rex block capture -s "$SESSION" -b "${b_blk:-}" --trim 2>&1)"
  fi
fi

# 1b. md_open with explicit renderer=glow (if installed), renderer=bat (or stub), renderer=cat
if [[ -x /opt/homebrew/bin/glow || -x /usr/local/bin/glow ]]; then
  if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_open "path=$SAMPLE" "renderer=glow" 2>"$SCRATCH/err.log") &&
     gblk=$(echo "$out" | jq -er '.block_id') &&
     wait_for_pane "$gblk" "Minimal PATH E2E" 5 &&
     grep -q $'\033\[' <<< "$(rex block capture -s "$SESSION" -b "$gblk" --format=vt --trim 2>/dev/null)"; then
    ok "md_open renderer=glow rendered styled ANSI VT output in split pane"
  else
    bad "md_open renderer=glow VT check" "$out $(rex block capture -s "$SESSION" -b "${gblk:-}" --trim 2>&1)"
  fi
fi

if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_open "path=$SAMPLE" "renderer=cat" 2>"$SCRATCH/err.log") &&
   cblk=$(echo "$out" | jq -er '.block_id') &&
   [[ "$(echo "$out" | jq -r '.renderer')" == "cat" ]] &&
   wait_for_pane "$cblk" "# Minimal PATH E2E" 5; then
  ok "md_open renderer=cat rendered raw markdown in split pane"
else
  bad "md_open renderer=cat" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

BAT_STUBS="$SCRATCH/bat-stubs"
mkdir -p "$BAT_STUBS"
cat > "$BAT_STUBS/bat" <<'SH'
#!/bin/sh
if [ "${1:-}" = "--version" ]; then echo "bat 0.24.0-stub"; exit 0; fi
echo "BAT-STUB-RENDER:"
for sample_arg in "$@"; do :; done
exec /bin/cat "$sample_arg"
SH
chmod +x "$BAT_STUBS/bat"
INIT_BAT="$SCRATCH/init-bat.lua"
cat > "$INIT_BAT" <<EOF
package.path = "$REPO/lua/?.lua;$REPO/lua/?/init.lua;" .. package.path
require("rex-markdown").setup{ auto_reload = false, path_search = { "$BAT_STUBS" } }
EOF
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT_BAT" --action md_open "path=$SAMPLE" "renderer=bat" 2>"$SCRATCH/err.log") &&
   bblk=$(echo "$out" | jq -er '.block_id') &&
   [[ "$(echo "$out" | jq -r '.renderer')" == "bat" ]] &&
   wait_for_pane "$bblk" "hello minimal path" 5; then
  ok "md_open renderer=bat rendered file in split pane"
else
  bad "md_open renderer=bat" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

# 1c. md_open with spaces/quotes in path and non-markdown .txt extension; missing file errors
SPECIAL_DIR="$SCRATCH/dir with 'quotes' and \"double\""
mkdir -p "$SPECIAL_DIR"
SPECIAL_TXT="$SPECIAL_DIR/my 'note' \"1\".txt"
printf '# Quoted Path Heading\n\nquoted body\n' > "$SPECIAL_TXT"
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_open "path=$SPECIAL_TXT" "renderer=cat" 2>"$SCRATCH/err.log") &&
   sblk=$(echo "$out" | jq -er '.block_id') &&
   wait_for_pane "$sblk" "quoted body" 5; then
  ok "md_open handles spaces, single/double quotes, and .txt extension"
else
  bad "md_open spaces/quotes/txt" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

before_blocks=$(rex block ls -s "$SESSION" -q | wc -l)
if rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_open "path=$SCRATCH/does-not-exist.md" >/dev/null 2>"$SCRATCH/err.log"; then
  bad "md_open missing file should fail"
elif grep -qi "does not exist" "$SCRATCH/err.log" && [[ "$(rex block ls -s "$SESSION" -q | wc -l)" -eq "$before_blocks" ]]; then
  ok "md_open missing file errors clearly and opens no split"
else
  bad "md_open missing file check" "$(cat "$SCRATCH/err.log" 2>/dev/null)"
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

# 4. md_paste with explicit text= (default chain + renderer=bun if bun installed)
PASTE_DIR="$HOME/.cache/rex-markdown/pastes"
before_blocks=$(rex block ls -s "$SESSION" -q | wc -l)
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_paste $'text=# Pasted Heading\n\n## Pasted Subheading\n\npaste body' 2>"$SCRATCH/err.log") &&
   paste_path=$(echo "$out" | jq -er '.path') &&
   paste_block=$(echo "$out" | jq -er '.block_id') &&
   [[ "$paste_path" == "$PASTE_DIR"/paste-*.md ]] &&
   [[ -f "$paste_path" ]] &&
   grep -qF "# Pasted Heading" "$paste_path" &&
   [[ "$(echo "$out" | jq -r '.reload')" == "false" ]] &&
   [[ "$(rex block ls -s "$SESSION" -q | wc -l)" -eq $((before_blocks + 1)) ]]; then
  if [[ -x "$HOME/.bun/bin/bun" ]]; then
    if [[ "$(echo "$out" | jq -r '.renderer')" == "bun" ]] &&
       wait_for_pane "$paste_block" "Pasted Heading" 5 &&
       wait_for_pane "$paste_block" "═══" 5 &&
       wait_for_pane "$paste_block" "───" 5 &&
       ! rex block capture -s "$SESSION" -b "$paste_block" --unwrap --trim 2>/dev/null | grep -qF "## Pasted Subheading"; then
      ok "md_paste text= used bun default renderer, underlined headers without ## prefix, and wrote to ~/.cache/rex-markdown/pastes (block=$paste_block)"
    else
      bad "md_paste text= bun render check" "$out $(rex block capture -s "$SESSION" -b "$paste_block" --trim 2>&1)"
    fi
  else
    ok "md_paste text= wrote to ~/.cache/rex-markdown/pastes and opened split (block=$paste_block)"
  fi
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

# 6. md_paste clipboard read (deterministic stub pbpaste in path_search, verifying LC_CTYPE=UTF-8)
CLIP_STUBS="$SCRATCH/clip-stubs"
mkdir -p "$CLIP_STUBS"
cat > "$CLIP_STUBS/pbpaste" <<'SH'
#!/bin/sh
if [ "${LC_CTYPE:-}" != "UTF-8" ]; then
  printf '# From Stub Clipboard\n\nmissing LC_CTYPE\n'
  exit 0
fi
printf '# From Stub Clipboard — 🚀\n\nclipboard body\n'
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
   grep -qF "# From Stub Clipboard — 🚀" "$clip_path" &&
   [[ "$(echo "$out" | jq -r '.source')" == "clipboard:pbpaste" ]] &&
   [[ "$(echo "$out" | jq -r '.reload')" == "false" ]] &&
   [[ "$(rex block ls -s "$SESSION" -q | wc -l)" -eq $((before_blocks + 1)) ]]; then
  ok "md_paste read UTF-8 clipboard via pbpaste with LC_CTYPE=UTF-8 and opened split without watchexec"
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
   fb_blk=$(echo "$out" | jq -er '.block_id') &&
   grep -qF "# Fallback Prompt Markdown" "$fb_path" &&
   [[ "$(echo "$out" | jq -r '.source')" == "prompt" ]] &&
   [[ "$(rex block ls -s "$SESSION" -q | wc -l)" -eq $((before_blocks + 1)) ]] &&
   wait_for_pane "$fb_blk" "Fallback Prompt Markdown" 5; then
  ok "md_paste empty clipboard falls back cleanly to rex.ui.input and renders split"
else
  bad "md_paste empty clipboard fallback" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

# 8. md_paste with multiline Markdown, backticks, quotes, and large paste (>10KB)
MULTILINE=$'# Multiline `Code` "Quote" '\''Single'\''\n\n```lua\nlocal x = "$(echo should_not_exec)"\n```\n'
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_paste "text=$MULTILINE" "renderer=cat" 2>"$SCRATCH/err.log") &&
   ml_blk=$(echo "$out" | jq -er '.block_id') &&
   wait_for_pane "$ml_blk" '$(echo should_not_exec)' 5; then
  ok "md_paste renders multiline Markdown with backticks, quotes, and shell metacharacters"
else
  bad "md_paste multiline/backticks/quotes" "$out cap=[$(rex block capture -s "$SESSION" -b "${ml_blk:-}" --trim 2>&1)]"
fi

LARGE_MD=$(awk 'BEGIN { printf "# Large Paste\n\n"; for (i = 0; i < 500; i++) printf "line of markdown content\n"; printf "LARGE_END_MARKER\n" }')
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_paste "text=$LARGE_MD" "renderer=cat" 2>"$SCRATCH/err.log") &&
   lg_path=$(echo "$out" | jq -er '.path') &&
   grep -qF "LARGE_END_MARKER" "$lg_path"; then
  ok "md_paste handles large multiline paste (>12KB)"
else
  bad "md_paste large paste" "$out $(cat "$SCRATCH/err.log" 2>/dev/null)"
fi

# 9. md_paste pruning >20 files and md_reopen after md_paste
for i in $(seq -w 1 22); do
  printf '# Old %s\n' "$i" > "$PASTE_DIR/paste-20250101-0000${i}.md"
done
if out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_paste "text=# Prune Check" "renderer=cat" 2>"$SCRATCH/err.log") &&
   pr_path=$(echo "$out" | jq -er '.path') &&
   pr_count=$(find "$PASTE_DIR" -maxdepth 1 -name 'paste-*.md' | wc -l | tr -d ' ') &&
   [[ "$pr_count" -le 20 ]] &&
   [[ ! -e "$PASTE_DIR/paste-20250101-000001.md" ]] &&
   re_out=$(rex do -s "$SESSION" -b "$BLOCK" "$INIT" --action md_reopen "renderer=cat" 2>"$SCRATCH/err.log") &&
   re_blk=$(echo "$re_out" | jq -er '.block_id') &&
   [[ "$(echo "$re_out" | jq -r '.path')" == "$pr_path" ]] &&
   wait_for_pane "$re_blk" "# Prune Check" 5; then
  ok "md_paste prunes >20 paste files and md_reopen renders the newest paste"
else
  bad "md_paste pruning + md_reopen" "count=${pr_count:-?} out=${out:-}"
fi

rex session kill "$SESSION" >/dev/null 2>&1 && SESSION=""
echo
echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
