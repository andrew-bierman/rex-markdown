#!/usr/bin/env bash
if [[ ${1:-} != --fixture ]]; then
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  exec python3 -I "$here/../isolated-rex.py" bash "$here/smoke.sh" --fixture "$@"
fi
if [[ ${REX_TEST_SOCKET:-} != "$HOME/rex.sock" || ! -S "$HOME/rex.sock" ||
      $(command -v rex) != "$HOME/bin/rex" ]]; then
  echo "Missing isolated Rex fixture" >&2
  exit 2
fi
shift
set -u

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SCRATCH="$HOME/.cache/rex-markdown/smoke"
LABEL="rex-markdown-test"
export TMPDIR="$SCRATCH/tmp"
mkdir -p "$SCRATCH/stubs" "$TMPDIR"

pass=0 fail=0 skip=0
ok()   { pass=$((pass + 1)); echo "ok   $1"; }
bad()  { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '     %s\n' "$2"; }
skp()  { skip=$((skip + 1)); echo "SKIP $1"; }

SESSION=""
cleanup() {
  [ -n "$SESSION" ] && rex session kill "$SESSION" >/dev/null 2>&1
}
trap cleanup EXIT

SESSION=$(rex session new "$LABEL" -c "$SCRATCH" --shell=none --keep-open --json -- sleep 600 | jq -er '.session_id')
if [ -z "$SESSION" ]; then echo "could not create a throwaway session"; exit 2; fi
echo "session $SESSION ($LABEL) on $REX_TEST_SOCKET"
INITIAL_BLOCK=$(rex block ls -s "$SESSION" -q --short=false | head -n 1)

# Stub renderers: fake-renderer.sh answers the version probe and prints its argv and the file state.
ln -sf "$REPO/tests/rex/fake-renderer.sh" "$SCRATCH/stubs/glow"
ln -sf "$REPO/tests/rex/fake-renderer.sh" "$SCRATCH/stubs/cat-stub"
printf '#!/bin/sh\necho "broken stub" >&2\nexit 1\n' > "$SCRATCH/stubs/mdd"
chmod +x "$SCRATCH/stubs/mdd"

# The launcher strips mise's user config. A working pinned binary can arrive on PATH.
WX_DIR=""
if WX_BIN=$(command -v watchexec) && "$WX_BIN" --version 2>/dev/null | grep -qE '^watchexec 2\.8\.0([[:space:]]|$)'; then
  WX_DIR=$(dirname "$WX_BIN")
fi

SAMPLE="$SCRATCH/sample.md"
printf '# Sample heading\n\nfirst line\n' > "$SAMPLE"

# make_init NAME LUA_SETUP_BODY  -> writes $SCRATCH/NAME.lua that loads the module from this checkout.
make_init() {
  cat > "$SCRATCH/$1.lua" <<EOF
package.path = "$REPO/lua/?.lua;$REPO/lua/?/init.lua;" .. package.path
$2
EOF
}

rexdo() { # rexdo INIT ACTION [k=v...] -> prints the action output (stdout and stderr)
  local init=$1 action=$2; shift 2
  rex do -s "$SESSION" "$SCRATCH/$init.lua" --action "$action" "$@" 2>&1
}
block_count() { rex block ls -s "$SESSION" -q | wc -l; }
block_from() { sed -n 's/.*"block_id":"\([^"]*\)".*/\1/p' | head -n 1; }
capture() { rex block capture -s "$SESSION" -b "$1" --trim 2>&1; }
wait_for() { # wait_for BLOCK PATTERN SECONDS
  local i
  for i in $(seq 1 "$3"); do
    capture "$1" | tr -d '\n' | grep -qF -- "$2" && return 0
    sleep 1
  done
  return 1
}

STUBS="$SCRATCH/stubs"
WXPATH="\"$STUBS\""
[ -n "$WX_DIR" ] && WXPATH="\"$STUBS\", \"$WX_DIR\""

# 1. The module loads in a config without calling any Rex API at load time.
make_init cfg "require('rex-markdown').setup{ renderers = { 'glow' }, path_search = { $WXPATH } }"
out=$(rex config check "$SCRATCH/cfg.lua" 2>&1); code=$?
if [ $code -eq 0 ] && echo "$out" | grep -q "actions: 4" && ! echo "$out" | grep -qi "warn"; then
  ok "rex config check passes and the module registers 4 actions"
else
  bad "rex config check" "$out"
fi

# 2. md_open with a path opens a split that runs the chosen renderer with the argv rex-markdown built.
before=$(block_count)
out=$(rexdo cfg md_open path="$SAMPLE")
blk=$(echo "$out" | block_from)
if [ -n "$blk" ] && [ "$(block_count)" -eq $((before + 1)) ]; then
  ok "md_open path=... opens exactly one new block"
else
  bad "md_open path=..." "$out"
fi
if [ -n "$WX_DIR" ]; then
  printf '%s\0' glow "$SAMPLE" > "$SCRATCH/expected.argv"
  for i in $(seq 1 100); do
    [ -s "$HOME/.cache/rex-markdown/renderer.argv" ] && break
    sleep 0.1
  done
  wait_for "$blk" "FAKE-RENDERER name=glow argv=$SAMPLE" 10 && cmp -s "$SCRATCH/expected.argv" "$HOME/.cache/rex-markdown/renderer.argv" \
    && ok "pane shows watchexec running the stub glow on the file, without the pager flag" \
    || bad "pane argv under watchexec" "$(capture "$blk")"
else
  skp "wrapper check (needs watchexec 2.8.0)"
fi

check_linked_reload() {
  local link="$SCRATCH/links/$1" target="$SCRATCH/docs/$2"
  local before out link_blk reopen_blk
  mkdir -p "$SCRATCH/links" "$SCRATCH/docs"
  printf '# Linked heading\n\nLINKED-INITIAL\n' > "$target"
  ln -s "../docs/$2" "$link"
  before=$(block_count)
  out=$(rexdo cfg md_open path="$link")
  link_blk=$(echo "$out" | block_from)
  if [ -n "$link_blk" ] && [ "$(block_count)" -eq $((before + 1)) ] &&
     grep -Fq "\"path\":\"$link\"" <<< "$out" && grep -Fq '"reload":true' <<< "$out"; then
    ok "md_open reports $1 with reload enabled for target $2"

    wait_for "$link_blk" "last=LINKED-INITIAL" 10 \
      && ok "linked preview pane $link_blk shows LINKED-INITIAL from $2" \
      || bad "initial linked preview for $2" "$(capture "$link_blk")"
    printf 'LINKED-TARGET-EDIT\n' >> "$target"
    if wait_for "$link_blk" "last=LINKED-TARGET-EDIT" 10 && [ "$(block_count)" -eq $((before + 1)) ]; then
      ok "linked preview pane $link_blk shows LINKED-TARGET-EDIT after appending to $2 with no new split"
    else
      bad "same-pane reload after appending to $2" "$(capture "$link_blk")"
    fi

    if [ "$(cat "$HOME/.cache/rex-markdown/last" 2>/dev/null)" = "$link" ]; then
      ok "the reopen cache stores the opened link path for $1"
    else
      bad "linked preview cache path for $1"
    fi
    out=$(rexdo cfg md_reopen)
    reopen_blk=$(echo "$out" | block_from)
    if [ -n "$reopen_blk" ] && [ "$(block_count)" -eq $((before + 2)) ] &&
       grep -Fq "\"path\":\"$link\"" <<< "$out" && wait_for "$reopen_blk" "last=LINKED-TARGET-EDIT" 10; then
      ok "md_reopen reports $1 and renders the edited $2"
    else
      bad "reopen linked preview for $2" "$out"
    fi
  else
    bad "open linked preview for $2" "$out"
  fi
}

# 3. Reload: edits re-run the renderer in the pane within 10 seconds.
if [ -n "$WX_DIR" ]; then
  echo "appended line" >> "$SAMPLE"
  wait_for "$blk" "last=appended line" 10 \
    && ok "append is picked up by the watcher within 10s" \
    || bad "reload after append" "$(capture "$blk")"
  # An editor-style save replaces the file with a new inode.
  printf '# Sample heading\n\nreplaced file\n' > "$SAMPLE.new" && mv "$SAMPLE.new" "$SAMPLE"
  wait_for "$blk" "last=replaced file" 10 \
    && ok "ordinary preview pane $blk shows 'replaced file' after replace-by-rename" \
    || bad "reload after rename" "$(capture "$blk")"

  check_linked_reload notes.md -source.md
  check_linked_reload at-notes.md @source.md
else
  skp "ordinary-file replace-by-rename reload (needs watchexec 2.8.0)"
  skp "linked target edit and reopen (needs watchexec 2.8.0)"
fi

# 4. The invoking block keeps focus (new_split focus = false), and the split is beside it.
inspect=$(rex session inspect "$SESSION" --json 2>&1 | tr -d '\n ')
if echo "$inspect" | grep -q "\"focused_block_id\":\"$INITIAL_BLOCK\"" \
   && echo "$inspect" | grep -q '"direction":"horizontal","ratio":0.5'; then
  ok "the invoking block stays focused and the split is horizontal at 0.5"
else
  bad "focus and layout" "$inspect"
fi

# 5. Real glow under watchexec re-renders when the file changes.
if [ -n "$WX_DIR" ] && command -v glow >/dev/null; then
  make_init real "require('rex-markdown').setup{ renderers = { 'glow' }, path_search = { \"$WX_DIR\" } }"
  printf '# Real heading\n\nbody\n' > "$SAMPLE"
  out=$(rexdo real md_open path="$SAMPLE")
  rblk=$(echo "$out" | block_from)
  echo "$out" | grep -q '"renderer":"glow"' || bad "real glow chosen" "$out"
  wait_for "$rblk" "Real heading" 10 && ok "real glow rendered the heading" || bad "real glow render" "$(capture "$rblk")"
  echo "MARKER-ONE" >> "$SAMPLE"
  wait_for "$rblk" "MARKER-ONE" 10 && ok "real glow re-rendered after an append" || bad "real glow reload" "$(capture "$rblk")"
else
  skp "real glow reload check (needs glow and watchexec 2.8.0)"
fi

# 6. Fallback: a missing renderer and a binary that is present but broken are skipped and reported.
make_init fb "require('rex-markdown').setup{ renderers = { 'rdxt', 'mddog', 'glow' }, auto_reload = false, path_search = { \"$STUBS\" } }"
if command -v rdxt >/dev/null; then
  skp "missing-renderer fallback: rdxt is installed here, cannot test its absence"
else
  out=$(rexdo fb md_open path="$SAMPLE")
  if echo "$out" | grep -q '"renderer":"glow"' && echo "$out" | grep -q 'rdxt (`rdxt` not found)' \
     && echo "$out" | grep -q 'mddog (`'"$STUBS"'/mdd` is present but does not run'; then
    ok "fallback skips missing rdxt and broken mdd, runs glow, and reports both"
  else
    bad "fallback chain" "$out"
  fi
fi

# 7. Forcing a renderer, and the errors that must not open a split.
make_init force "require('rex-markdown').setup{ renderers = { 'glow' }, auto_reload = false, path_search = { \"$STUBS\" } }"
out=$(rexdo force md_open path="$SAMPLE" renderer=cat)
if echo "$out" | grep -q '"renderer":"cat"'; then ok "renderer=cat is forced even though the chain lists glow"; else bad "forced renderer" "$out"; fi

before=$(block_count)
out=$(rexdo force md_open path="$SAMPLE" renderer=nope)
if echo "$out" | grep -q 'unknown renderer `nope`' && echo "$out" | grep -q glow && [ "$(block_count)" -eq "$before" ]; then
  ok "renderer=nope errors, names the valid renderers, opens nothing"
else
  bad "renderer=nope" "$out"
fi

out=$(rexdo force md_open path="$SCRATCH/does-not-exist.md")
if echo "$out" | grep -q 'cannot read' && [ "$(block_count)" -eq "$before" ]; then
  ok "missing file errors and opens nothing"
else
  bad "missing file" "$out"
fi

make_init none "require('rex-markdown').setup{ renderers = { 'mddog' }, path_search = { \"$STUBS\" } }"
out=$(rexdo none md_open path="$SAMPLE")
if echo "$out" | grep -q 'no usable renderer' && [ "$(block_count)" -eq "$before" ]; then
  ok "every renderer unusable: visible error with the skip list, nothing opened"
else
  bad "exhausted chain" "$out"
fi

# 7b. Unsafe inputs: FIFO, directory, and a shell-hostile file name.
before=$(block_count)
mkfifo "$SCRATCH/fifo.md" 2>/dev/null
out=$(rexdo force md_open path="$SCRATCH/fifo.md")
if echo "$out" | grep -q 'not a regular file' && [ "$(block_count)" -eq "$before" ]; then
  ok "a FIFO is rejected without blocking"
else
  bad "fifo" "$out"
fi
rm -f "$SCRATCH/fifo.md"
out=$(rexdo force md_open path="$SCRATCH")
if echo "$out" | grep -q 'not a regular file' && [ "$(block_count)" -eq "$before" ]; then
  ok "a directory is rejected"
else
  bad "directory" "$out"
fi

if [ -n "$WX_DIR" ]; then
  INJ="$SCRATCH/inj"
  rm -rf "$INJ"; mkdir -p "$INJ"
  EVIL='a b;touch PWNED $(touch PWNED2).md'
  printf '# evil\n' > "$INJ/$EVIL"
  make_init inj "require('rex-markdown').setup{ renderers = { 'glow' }, path_search = { $WXPATH } }"
  out=$(rexdo inj md_open path="$INJ/$EVIL")
  iblk=$(echo "$out" | block_from)
  rendered=1
  wait_for "$iblk" "FAKE-RENDERER" 10 >/dev/null || rendered=0
  sleep 2
  if [ "$rendered" -eq 0 ]; then
    bad "shell injection: the hostile file never rendered, so nothing was checked" "$out"
  elif [ -n "$iblk" ] && [ ! -e "$INJ/PWNED" ] && [ ! -e "$INJ/PWNED2" ] && ls "$INJ" | grep -q '^PWNED' ; then
    bad "shell injection: side-effect file appeared" "$(ls "$INJ")"
  elif [ -n "$iblk" ] && [ ! -e "$INJ/PWNED" ] && [ ! -e "$INJ/PWNED2" ] && [ ! -e "$SCRATCH/PWNED" ]; then
    ok "file name with space, ; and \$() runs no side-effect command"
  else
    bad "shell injection" "$out | $(ls "$INJ")"
  fi
else
  skp "shell-injection check (needs watchexec 2.8.0)"
fi

# 7c. A dead shim earlier in the search path must not hide a working binary later in it.
mkdir -p "$SCRATCH/dead"
printf '#!/bin/sh\necho "No version is set" >&2\nexit 1\n' > "$SCRATCH/dead/glow"
chmod +x "$SCRATCH/dead/glow"
make_init dead "require('rex-markdown').setup{ renderers = { 'glow' }, auto_reload = false, path_search = { \"$SCRATCH/dead\", \"$STUBS\" } }"
out=$(rexdo dead md_open path="$SAMPLE")
if echo "$out" | grep -q '"renderer":"glow"'; then ok "a dead shim before a working binary is skipped"; else bad "dead shim" "$out"; fi

# 8. md_reopen: nothing recorded yet, then the last file after an open.
before=$(block_count)
rm -f "$HOME/.cache/rex-markdown/last"
out=$(rexdo force md_reopen)
if echo "$out" | grep -q 'no previous file' && [ "$(block_count)" -eq "$before" ]; then
  ok "md_reopen before any open says so and opens nothing"
else
  bad "md_reopen with no state" "$out"
fi
rexdo force md_open path="$SAMPLE" >/dev/null
if [ "$(cat "$HOME/.cache/rex-markdown/last" 2>/dev/null)" = "$SAMPLE" ]; then ok "md_open recorded the file under ~/.cache/rex-markdown/last"; else bad "last file state"; fi
out=$(rexdo force md_reopen)
if echo "$out" | grep -q "\"path\":\"$SAMPLE\""; then ok "md_reopen opens the last file again"; else bad "md_reopen" "$out"; fi

# 9. Picker flow with rex.ui.pick replaced by a stub that records its items and picks the first.
mkdir -p "$SCRATCH/repo/docs" "$SCRATCH/repo/src"
printf '# readme\n' > "$SCRATCH/repo/README.md"
printf '# plan\n' > "$SCRATCH/repo/docs/PLAN.md"
printf '# notes\n' > "$SCRATCH/repo/src/notes.md"
make_init pick "
rex.ui.pick = function(t) local ids = {} for i, it in ipairs(t.items) do ids[i] = it.id end
  local f = io.open('$SCRATCH/pick-items.txt', 'w') f:write(table.concat(ids, '\n'), '\n') f:close() return t.items[1].id end
require('rex-markdown').setup{ renderers = { 'glow' }, auto_reload = false, root = '$SCRATCH/repo', path_search = { \"$STUBS\" } }"
rm -f "$SCRATCH/pick-items.txt"
out=$(rexdo pick md_pick)
if [ "$(cat "$SCRATCH/pick-items.txt" 2>/dev/null)" = "$SCRATCH/repo/README.md
$SCRATCH/repo/docs/PLAN.md
$SCRATCH/repo/src/notes.md" ] && echo "$out" | grep -q '"path":"'"$SCRATCH"'/repo/README.md"'; then
  ok "md_pick lists the repo's Markdown (top-level and plans first) and opens the choice"
else
  bad "md_pick" "$out | items: $(cat "$SCRATCH/pick-items.txt" 2>/dev/null)"
fi

# The invoking pane has a different cwd from the session. Only its files belong in the picker.
mkdir -p "$SCRATCH/pane-root"
printf '# Pane-root marker\n' > "$SCRATCH/pane-root/invoking.md"
pane=$(rex run -s "$SESSION" --label picker-origin --focus=false --shell=none \
  -c "$SCRATCH/pane-root" --json -- sleep 600 | jq -er '.block_ids[0]')
make_init cwd_pick '
rex.ui.pick = function(spec)
  assert(#spec.items == 1, "picker should only see invoking-pane files")
  assert(spec.items[1].title == "invoking.md", spec.items[1].id)
  local cancelled = os.getenv("REX_MARKDOWN_TEST_CANCEL")
  if cancelled and cancelled ~= "" then
    local marker = assert(io.open(cancelled, "w"))
    marker:write(spec.items[1].id, "\n")
    marker:close()
    return nil
  end
  return spec.items[1].id
end
require("rex-markdown").setup{ renderers = { "cat" }, auto_reload = false }
'
invoke_picker() {
  REX_MARKDOWN_TEST_CANCEL=$1 rex do -s "$SESSION" -b "$pane" "$SCRATCH/cwd_pick.lua" --action md_pick
}
before=$(block_count)
expected="$(cd "$SCRATCH/pane-root" && pwd -P)/invoking.md"
previous=$(cat "$HOME/.cache/rex-markdown/last")
marker="$SCRATCH/cancelled-item"
if out=$(invoke_picker "$marker") && [ "$(cat "$marker" 2>/dev/null)" = "$expected" ] &&
   [ "$(block_count)" -eq "$before" ] &&
   [ "$(cat "$HOME/.cache/rex-markdown/last")" = "$previous" ]; then
  ok "cancel from a different pane cwd opens nothing and preserves reopen state"
else
  bad "picker cancel from invoking pane" "$out"
fi
if out=$(invoke_picker "") && picker_block=$(echo "$out" | jq -er '.block_id') &&
   [ "$(echo "$out" | jq -er '.path')" = "$expected" ] &&
   [ "$(block_count)" -eq $((before + 1)) ] &&
   wait_for "$picker_block" 'Pane-root marker' 5; then
  ok "picker opens and renders the Markdown from the invoking pane cwd"
else
  bad "picker selection from invoking pane" "$out"
fi

# 9b. Pastes: two concurrent `rex do` runs (separate Lua states) in one second must not share a file,
# and a relative path in the state file must never be reopened.
make_init paste "require('rex-markdown').setup{ renderers = { 'cat' }, auto_reload = false }"
rm -rf "$HOME/.cache/rex-markdown/pastes"
rexdo paste md_paste text="# paste-one" > "$SCRATCH/paste-a.out" &
rexdo paste md_paste text="# paste-two" > "$SCRATCH/paste-b.out" &
wait
pa=$(grep '^{' "$SCRATCH/paste-a.out" | jq -r '.path // empty' 2>/dev/null)
pb=$(grep '^{' "$SCRATCH/paste-b.out" | jq -r '.path // empty' 2>/dev/null)
if [ -n "$pa" ] && [ -n "$pb" ] && [ "$pa" != "$pb" ] && grep -qx '# paste-one' "$pa" && grep -qx '# paste-two' "$pb"; then
  ok "concurrent pastes get distinct files and neither overwrites the other"
else
  bad "concurrent pastes" "$(cat "$SCRATCH/paste-a.out" "$SCRATCH/paste-b.out")"
fi
before=$(block_count)
printf 'relative/stale.md\n' > "$HOME/.cache/rex-markdown/last"
out=$(rexdo paste md_reopen)
if echo "$out" | grep -q 'no previous file' && [ "$(block_count)" -eq "$before" ]; then
  ok "md_reopen ignores a relative path in the state file"
else
  bad "md_reopen with a relative state file" "$out"
fi

# 10. Cleanup check happens after the trap kills the session; do it explicitly here too.
rex session kill "$SESSION" >/dev/null 2>&1 && SESSION=""
left=$(rex ls 2>/dev/null | grep -c "$LABEL")
if [ "$left" -eq 0 ]; then ok "no session labelled $LABEL is left behind"; else bad "leftover sessions" "$left"; fi

echo
echo "$pass passed, $fail failed, $skip skipped"
[ "$fail" -eq 0 ] && [ "$skip" -eq 0 ]
