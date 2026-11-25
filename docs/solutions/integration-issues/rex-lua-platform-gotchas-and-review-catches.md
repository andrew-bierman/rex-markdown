---
title: Rex Lua platform gotchas and what review caught in rex-markdown
date: 2026-11-24
category: integration-issues
module: rex-markdown
problem_type: integration_issue
component: tooling
symptoms:
  - "A Rex prompt returns nil without asking anyone"
  - "A rex.on handler never fires for another session"
  - "md_open hangs on a named pipe, or runs commands embedded in a file name"
  - "A renderer that is on PATH or in the mise shims opens a pane that only prints an error"
root_cause: wrong_api
resolution_type: code_fix
severity: high
retire_when: "Rex leaves preview (0.1.0-preview.22 today). Re-read the Lua, Lua Events and Custom UI pages of ~/.cache/rex-docs/llms-full.txt and compare each rule below."
tags: [rex, lua, prompts, events, watchexec, kitty-graphics, renderer-fallback]
---

# Rex Lua platform gotchas and what review caught in rex-markdown

## Context

rex-markdown is a Lua module that opens Markdown in a Rex split. Building it showed which platform rules are easy to
get wrong, and an independent review found real defects in the first version. Each item below is either
protected by a test in `tests/core_test.lua` or `tests/rex/smoke.sh`, or it has no test and the text here is
the only record. The fixes are in commits c03b70b and a039807 (local, not pushed).

## Guidance

### Rex platform rules (from the Rex docs, cached at `~/.cache/rex-docs/llms-full.txt`)

- **Prompts only work inside an action's `run`.** The docs, section "Where You Can Ask", say `rex.ui.pick`
  and `rex.ui.input` return `nil` without asking inside `rex.bind` functions, `rex.on` handlers, the top
  level of the config, `pcall`/`xpcall`, actions run by `rex.invoke`, and library callbacks such as a
  `table.sort` comparator. Never wrap the pick call in `pcall`. The picker in `init.lua` is called directly
  from `run`. Probes such as `rex.block.call` are fine inside `pcall` (line 486) because they do not prompt.
- **Event scope is one session by default.** Lua Events, "Event Scope": a `rex do` script hears only the
  session it ran in or the one named with `-s`; `--all` hears every session. `rex.on` belongs in `rex do`
  scripts, and handlers must be registered while the script first runs. rex-markdown registers no handlers. Block
  events need `rex events -s SESSION --json` when inspecting from outside. A watcher written against the
  wrong scope fails silently.
- **No shell in `rex.exec`, no `io.popen`.** Commands are argv lists. Actions time out at 30 s, so every
  `rex.exec` call passes its own short `timeout`.
- **Split behaviour.** `rex.session.new_split` with `anchor_id = ctx.block_id`, `focus = false`, horizontal,
  `side = "after"`, ratio 0.5 leaves the invoking pane focused (confirmed with `rex session inspect`). A nil
  `anchor_id` splits the focused block. Each call adds a pane; there is no verified close API.
  A terminal block with `shell = "none"` gets the server's `PATH`, which lacks mise installs, so binaries are
  resolved to absolute paths first. A session with no window attached reports 80x24, so width must be set
  explicitly.
- **Kitty graphics.** Rex's terminal answers kitty graphics queries (confirmed), and mdfried draws heading
  placeholder cells there. Whether the Linux or Mac client paints the pixels could not be checked from the
  server. Graphics renderers therefore stay behind a text fallback, and `renderer=glow` forces text. The
  README lists this as UNTESTED; do not promote it without a client screenshot.

### Renderer fallbacks

- A mise shim exists for any tool ever installed, even with no active version. Probe each readable candidate
  in order and keep the first that runs; do not stop at the first file found. Require the executable bit.
- Probe `cat` with `/dev/null`, not `--version`: BSD, macOS and busybox cat have no `--version`.
- `mdfried` blocks on a font prompt unless `font_family` is configured, so it is skipped without one.
- Order the default chain by what was verified here (glow, mdfried, mdcat, bat, cat). rdxt was never run, and
  mddog `@latest` resolved 1.3.0 with no Linux asset (pin `v1.4.0`).

### What review caught, and where each fix is held

| Defect | Held by |
|---|---|
| watchexec runs its command through a shell, so a file named `a b;touch X $(touch Y).md` executed code. Fix: `--shell=none` before `--`. | unit test on the argv, smoke case with a hostile file name |
| `io.open` on a FIFO blocks forever, and the 30 s action timeout did not rescue it. Validate with `rex.exec{"test","-f",path}`, never by opening. | smoke case (FIFO returns "not a regular file") |
| Dead shim hid a working binary | smoke case with a dead shim ahead of a working one |
| `cat --version` probe | unit test |
| `~` not expanded in `root` and `path_search`; picker scanned `$HOME` with no root | unit test for `expand_home`; no test for the no-root error path |
| `rg --files` without `--follow -0` dropped symlinks and split names containing a newline | smoke case |
| Directories and huge files accepted; picker truncated at 2000 with no notice | directories refused (smoke); the 5 MB warning and the title notice are UNTESTED |

## Why This Matters

The Rex rules fail quietly (a `nil` from a prompt, an event never delivered) and the Rex docs are the only
source. The shell and FIFO defects come from trusting inputs that a repo controls: any repository can ship a
file name. Anything that opens, lists or runs a user-controlled path must go through an argv-only exec and a
type check that does not open the path.

## When to Apply

- Adding a prompt, `rex.on` handler or watcher to rex-markdown.
- Adding a renderer adapter or changing the default chain.
- Passing any file name to a child process.

## Related

- `docs/DESIGN.md`, "Renderer facts", "Split recipe (confirmed)", "Known gaps"
- `README.md`, "Verified and UNTESTED"
