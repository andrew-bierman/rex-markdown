---
title: rex-markdown Markdown Viewer for Rex - Plan
type: feat
date: 2026-11-24
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# rex-markdown Markdown Viewer for Rex - Plan

**Target repo:** `~/Code/rex-markdown` (new, `git init`, branch `main`, local only).

## Goal Capsule

- **Objective:** Someone working in Rex can read the repo's Markdown (plans, `AGENTS.md`, README, design docs) in a pane beside their terminal, and see it update while an agent edits it, without leaving Rex or wiring a renderer by hand.
- **Means:** A thin Lua module that registers Rex actions and opens a split running an existing renderer chosen from an ordered fallback chain (KTD1).
- **Authority:** the user's brief, then this plan, then the research notes in `~/.cache/rex-markdown/research.md`. Rex docs at `~/.cache/rex-docs/llms-full.txt` outrank memory about Rex behavior.
- **Stop conditions:** stop and report if delivering a unit would require editing `~/.config/rex/init.lua`, the dotfiles repo, shell rc files, or a live user session; or if a needed Rex API turns out not to exist (do not invent API names, flags, or renderer options).
- **Execution profile:** one PR-sized change, delivered as small local commits (Gitmoji subjects, `Co-Authored-By` trailer). No remote, push, publish, or LICENSE.
- **Finishes and ships:** `ce-work` builds and verifies locally. Whether to publish is the user's call later.

---

## Product Contract

### Summary

rex-markdown is one Lua module for Rex plus docs. It adds a file picker over the repo's Markdown files, opens the chosen file in a split beside the current pane, keeps it live-reloading, falls back across renderers when the preferred one is missing, and exposes `md_open path=...` so agents can script it. It is an orchestration layer, not a renderer, and has no native window and no editor.

### Problem Frame

A Rex pane can only hold a terminal, so reading Markdown means leaving Rex or running a renderer by hand each time. The natural moment is an agent writing a plan file while the user watches it change. Existing Rex tools cover pieces: `rdxt` (travelingflwr/rex-doc) has a picker plus one reader with 400 ms poll reload, and `mddog` has a kitty-graphics viewer with notify-based reload. None offers renderer fallbacks, one settings table, a path-taking scriptable action, or re-open-last (research section 1). The Swift code in the rexweb-style repos is a macOS native overlay for WebKit, which is why it is out of scope and not portable here.

### Requirements

**Opening**

- R1. `md_pick` shows a `rex.ui.pick` of the repo's Markdown files (configurable glob) and opens the choice in a split beside the current pane without taking focus.
- R2. `md_open` accepts an optional `path` argument and an optional `renderer` argument. With a path it opens that file directly (`rex do md_open path=/abs/file.md`); without one it behaves like `md_pick`. `renderer=NAME` forces one renderer for that call (the escape hatch for OQ1).
- R3. `md_reopen` opens the last file again, remembered across Rex config reloads.

**Renderers**

- R4. `setup{}` takes an ordered `renderers` list. The first one that is installed and usable opens the file. The default chain is `rdxt`, `mddog`, `mdfried`, `glow`, `mdcat`, `bat`, `cat`.
- R5. A missing or unusable renderer is skipped, and the user is told which renderer actually ran and which were skipped and why. Exhausting the chain is a visible error, not a silent no-op.
- R6. Width and theme are passed only to renderers whose `--help` documents a matching flag; for the others the setting is ignored and the docs say so.

**Live reload**

- R7. With `auto_reload = true` (default) the pane re-renders when the file changes. The watcher lives inside the pane command (the renderer's own watch mode, or `watchexec`), never in Lua.
- R8. When a renderer has no reload and `watchexec` is absent, the file still opens, without reload, and the notice says reload is off.

**Safety and honesty**

- R9. Local only: when the action runs against a remote host the module refuses with a clear message.
- R10. The module never edits `init.lua`, never writes outside `~/.cache/rex-markdown`, and never uses `/tmp`.
- R11. Every `rex.*` call carries a comment citing the Rex docs section it relies on. The README labels anything not verified on a real Rex server as UNTESTED.
- R12. `docs/DESIGN.md` has a "Prior art and libraries" section stating what is adopted and what is rejected, and why.

### Success Criteria

- On this machine, in a throwaway session, `md_open path=...` opens a split that shows the file rendered by the first available renderer, and appending a line to the file shows up within a few seconds for a renderer with reload.
- With the preferred renderer made unavailable, the same call opens the next one and reports the skip.
- A reader of the README can tell which claims were verified here and which were not.

### Scope Boundaries

Non-goals (outside this plan's identity):

- No native Swift or macOS window, no WebKit, no kitty-graphics drawing code of our own.
- No editor, no Markdown parser, no HTML export.
- No `rex.on` event handling, no background daemon, no panel or status-bar integration (Rex has no such API).
- No installer. The user adds one line to their own config.

Considered and not built (3.8):

- Auto-install of missing renderers. Failure is visible and cheap to fix by hand; revisit if users repeatedly hit it.
- A `split` setting (ratio, direction, side). The split is fixed at horizontal, after, ratio 0.5; the brief asks for no layout settings and it is cheap to add later if asked.
- Replacing a previously opened rex-markdown pane. Each open adds a split. Needs a block-close API this plan has not verified (see OQ6).
- A hand-rolled `inotifywait` reload loop. `watchexec` is installable via `mise` and is confirmed in a Rex pane.
- `frogmouth` in the default chain: no reload, and the mise install crashes on Python 3.14 (usable only as an opt-in entry via `uvx --python 3.12`).

#### Deferred to Follow-Up Work

- Pane reuse or replacement once a block-close or send-input API is confirmed.
- Remote-host support (would need `terminal.list_dir`-style API listing instead of `rex.exec`).
- Optional `rdxt open --split` adapter variant if the plain `rdxt FILE` command proves awkward.

### Dependencies and Assumptions

Dependencies are all optional runtime tools: `rdxt`, `mdd` (mddog, pinned to tag v1.4.0), `mdfried`, `glow`, `mdcat`, `bat`, `watchexec`, `rg`. The module needs none of them to load.

### Sources

- Research notes: `~/.cache/rex-markdown/research.md` (evidence labels CONFIRMED, SOURCE, UNTESTED as defined there). Renderer `--help` captures: `~/.cache/rex-markdown/help/*.txt`. Probes: `~/.cache/rex-markdown/probe/`. Prior-art clones: `~/.cache/rex-markdown/prior/`.
- Rex docs: `~/.cache/rex-docs/llms-full.txt` (Lua Scripts "Example: Run Tests in a Split", `session.new_split`, Lua reference `rex.layout`, Custom UI, action args, "Trying an Action Before Reloading").

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Orchestrate, do not render.** Every rendering concern goes to an existing maintained tool; the Lua module only chooses, builds a command, and opens a split. Rationale: the user required existing libraries over hand-rolled code, and `rdxt`, `mddog`, `mdfried`, `glow`, `mdcat`, `bat` already render. Governs R4, R12.
- KTD2. **Renderer adapters are data, not code paths.** Each adapter is a table: binary name, candidate locations, an argv template, flags it supports (width, theme), whether it has built-in reload, and whether it needs `watchexec`. A single builder turns adapter plus settings plus path into an argv. Rationale: adding a renderer is one table; the builder is unit-testable as pure Lua with no Rex present. Governs R4, R6.
- KTD3. **Watcher inside the pane command.** Reload uses the renderer's own mode (`mdfried --watch`, `rdxt`, `mddog` per source) or wraps the renderer as `watchexec -w FILE -c -r -- RENDERER ARGS FILE`. Rationale: actions die at 30 s and `rex.on` works only in `rex do` scripts (research section 4). Governs R7, R8.
- KTD4. **`glow` runs as pager only without reload.** With reload, `glow -w N FILE` (no `-p`) runs under `watchexec`, the confirmed combination; without reload, `glow -p FILE`. Governs R7.
- KTD5. **Absolute binary paths, no shell.** Use `shell = 'none'` and resolve each binary to an absolute path via a lookup that also searches `~/.local/share/mise/shims`, `~/.local/bin`, `~/.cargo/bin` and any `path_search` setting, because the server PATH lacks mise installs. Rationale: confirmed in research section 4. Governs R5.
- KTD6. **Skip a renderer rather than let it block.** `mdfried` is skipped unless its config sets `font_family` (otherwise it blocks on an interactive font prompt); the skip reason names the fix. `mddog` is only used as `mdd`. Governs R5.
- KTD7. **Last-file state is a module variable plus a file.** Write `~/.cache/rex-markdown/last` with `io.open` (confirmed to work in actions; `io.popen` is disabled). Governs R3, R10.
- KTD8. **Graphics renderers stay in the chain but are documented as unverified.** Rex's terminal answers kitty graphics queries (confirmed), but whether the attached Linux client paints pixels is untested, so text renderers sit behind them and the per-call `renderer=` argument lets a user force one. Governs R4, R11.
- KTD9. **Single Lua file for the module, plain Lua 5.1.** Pure functions (config merge, adapter selection, argv building) are separated from the thin Rex-facing layer so the first can run under a stock Lua 5.1/LuaJIT. Governs R11.

### High-Level Technical Design

```mermaid
flowchart TB
  A[rex do md_open / md_pick / md_reopen] --> B{remote host?}
  B -->|yes| X[refuse with message]
  B -->|no| C{path given?}
  C -->|no, md_open or md_pick| P[rex.exec rg --files glob, then rex.ui.pick]
  C -->|md_reopen| L[read last file]
  C -->|yes| R
  P --> R[resolve renderer: first usable in chain]
  L --> R
  R --> S{any usable?}
  S -->|no| E[error listing skipped renderers and reasons]
  S -->|yes| W[build argv, wrap in watchexec if reload needed]
  W --> N[rex.session.new_split with terminal block]
  N --> M[record last file, return notice: renderer used, skipped, reload on or off]
```

Directional sketch of one adapter (shape only, not implementation):

```text
adapter glow: binary "glow"
  watch mode (needs watchexec): argv = glow [-w N] [-s THEME] FILE
  no watch:                     argv = glow -p [-w N] [-s THEME] FILE
  reload: none built in
```

### Open Questions and Conservative Defaults

None block implementation. Each default is the safest choice and is revisited only on evidence.

- OQ1. Do the user's actual clients (Rex Qt/Rune on Linux, Mac app over tailscale) paint kitty images? Default: treat as unknown, keep text renderers in the chain, mark graphics paths UNTESTED in the README.
- OQ2. Should rex-markdown require `rdxt` or `mddog`? Default: no. They are optional adapters; absent ones are skipped.
- OQ3. Remote Rex hosts. Default: refuse when the action context shows a remote server. Exact context field to be confirmed in the docs at build time (research notes say rdxt checks `ctx.server`).
- OQ4. Width and theme flags for `rdxt` and `mddog`: `--help` documents none for `mdd`; `rdxt` has `-w` only in its `--print` mode. Default: pass nothing to either.
- OQ5. How a user loads the module from their own `init.lua` (`require` path vs `dofile`). Default: document `dofile` of an absolute path as the example only after confirming it in the docs; the plan does not edit any config.
- OQ6. Replacing an earlier rex-markdown pane. Default: every open adds a split, and the README says so. No close API is verified.
- OQ7. Pane cwd for the picker root. Default: a `root` setting, else the directory of the last opened file, else the action's working directory. `terminal.process` foreground cwd is best effort only (absent in the throwaway probe).
- OQ8. Theme mapping: `glow -s` takes a style name or JSON path, and `bat --theme <theme>` is documented in `~/.cache/rex-markdown/help/bat.txt`. Default: pass theme only to `glow` and `bat`; `mdfried` takes its theme from its own config file, so the setting is ignored there.
- OQ10. How the module finds a binary: the server PATH is not enough (mise installs are off it), and `io.popen` is disabled. Default: check candidate absolute paths with `io.open` over the search dirs, falling back to a `rex.exec` lookup if the docs show `os.getenv` is unavailable. Pick at build time from the docs; no new setting.
- OQ9. Test runner for pure-Lua unit tests. Default: LuaJIT or Lua 5.1 installed through `mise` into `~/.cache/rex-markdown`; if neither installs, fall back to running the pure tests through a `rex do` script. License: none chosen, no LICENSE file.

### Risks

- Overlap with `rdxt_open` is the main risk. If a user only wants `rdxt`, rex-markdown adds little; DESIGN.md says so plainly and states the added value (fallbacks, path argument, re-open-last, one settings table).
- `mddog` output is image tiles, so its look and reload are untested here; with `@latest`, mise resolves 1.3.0 which has no Linux asset, so docs must pin the v1.4.0 tag.
- Rex is `0.1.0-preview.22`; API names may change. Citations next to each `rex.*` call make drift easy to spot.

---

## Output Structure

```text
rex-markdown/
  lua/
    rex-markdown.lua            module: pure core plus thin Rex layer
  tests/
    core_test.lua         pure-Lua tests (config, adapters, argv builder)
    rex/
      smoke.sh            drives rex do against a throwaway session
      fake-renderer.sh    stub renderer used by smoke tests
  examples/
    init-snippet.lua      what a user adds to their own init.lua (never applied by us)
  docs/
    PLAN.md
    DESIGN.md
  README.md
  .gitignore
```

---

## Implementation Units

### U1. Repo scaffold and module core (config and adapter table)

- **Goal:** Create the repo layout and the pure part of the module: `setup{}` merge and validation, and the adapter table for the default chain.
- **Requirements:** R4, R6, R10, R11; KTD2, KTD9.
- **Dependencies:** none.
- **Files:** `lua/rex-markdown.lua`, `tests/core_test.lua`, `.gitignore`.
- **Approach:**
  - Define defaults: `renderers`, `width` (nil), `theme` (nil), `auto_reload` (true), `glob` (`*.md`), `root` (nil), `path_search` (extra dirs).
  - Validate unknown renderer names and wrong types with a clear error from `setup`.
  - Adapters for `rdxt`, `mddog` (binary `mdd`), `mdfried`, `glow`, `mdcat`, `bat`, `cat`, each declaring flags only after confirming them in `~/.cache/rex-markdown/help/*.txt`.
- **Patterns to follow:** adapter-as-data shape in KTD2.
- **Test scenarios:**
  - Happy path: `setup{}` with no arguments yields the documented defaults and the default chain order.
  - Happy path: a user `renderers = {"glow","bat"}` replaces the chain, it does not append.
  - Edge case: `width = 0` and `width = nil` are distinct; `nil` produces no width flag.
  - Error path: `renderers = {"nope"}` raises an error naming `nope` and the valid names.
  - Error path: `auto_reload = "yes"` raises a type error naming the key.
- **Verification:** the pure test file passes under the chosen Lua 5.1-compatible interpreter, and the module loads in `rex config check` without calling any Rex API at load time.

### U2. Command builder and renderer resolution

- **Goal:** Turn adapter, settings, file path, and discovered binary paths into an argv, wrapping with `watchexec` when reload is wanted and the renderer lacks it.
- **Requirements:** R4, R5, R6, R7, R8; KTD3, KTD4, KTD5, KTD6.
- **Dependencies:** U1.
- **Files:** `lua/rex-markdown.lua`, `tests/core_test.lua`.
- **Approach:**
  - A pure `resolve(chain, probe)` takes an injected `probe(name)` returning an absolute path or nil, plus a `config_has(font_family)` probe, and returns the chosen adapter, its argv, and a list of `{name, reason}` skips.
  - The Rex layer later supplies the real probe (U3); tests supply a stub.
  - `watchexec` wrapping: `watchexec -w FILE -c -r -- RENDERER ARGS FILE`, and `glow` without `-p` in that mode.
- **Execution note:** Test-first: write the argv expectations from the confirmed commands in the research notes before the builder.
- **Test scenarios:**
  - Happy path: chain `{glow}` with `auto_reload=false` yields `{glow_path, "-p", file}`.
  - Happy path: chain `{glow}` with `auto_reload=true` and watchexec present yields `watchexec -w FILE -c -r -- glow FILE` with no `-p`.
  - Happy path: `mdfried` with `auto_reload=true` yields `mdfried --watch FILE` and no `watchexec` wrapper.
  - Edge case: `auto_reload=true`, renderer without reload, no `watchexec` found: argv has no wrapper and the result flags `reload=off` with a reason (R8).
  - Edge case: `mdfried` first in chain but no `font_family` configured: skipped with a reason naming `font_family`, `glow` chosen.
  - Edge case: `width=100` appears as `-w 100` for `glow` and is dropped for `mdd` and `rdxt`.
  - Error path: every renderer missing: the result carries a skip list covering every adapter, and no chosen adapter.
  - Edge case: a path containing spaces stays a single argv element.
- **Verification:** all pure scenarios pass; the skip list ordering matches the chain order.

### U3. Rex layer: split opening, picker, state, actions

- **Goal:** Register `md_open`, `md_pick`, `md_reopen` through `rex.action`, find files, pick, open the split, persist the last file, and refuse remote hosts.
- **Requirements:** R1, R2, R3, R5, R9, R10, R11; KTD5, KTD7, KTD8.
- **Dependencies:** U1, U2.
- **Files:** `lua/rex-markdown.lua`, `examples/init-snippet.lua`, `tests/rex/smoke.sh`, `tests/rex/fake-renderer.sh`.
- **Approach:**
  - `setup{}` returns the module and registers the three actions. No Rex API call runs at load time (docs: load time has no client).
  - File list: `rex.exec{"rg","--files","-g",glob}` with `cwd`, capped at 2000 items for `rex.ui.pick`, sorted so plans and top-level docs come first; picker runs only inside the action's `run`.
  - Split: `rex.session.new_split` anchored on the invoking block (omit `anchor_id` when the context has no block id, which splits the focused block), `shell = "none"`, `cwd` set to the file's directory, `exit.on_completion = false`, `focus = false`, label `md`.
  - Binary lookup runs in the action (`rex.exec` of a lookup over the search dirs), cached for the action's lifetime only.
  - Persist the last path to `~/.cache/rex-markdown/last`; `md_reopen` with no last file reports that plainly.
  - Cite the Rex docs section next to each `rex.*` call (R11).
- **Patterns to follow:** the confirmed `probe/probe_split.lua` shape in `~/.cache/rex-markdown/probe/`.
- **Test scenarios:**
  - Integration: `rex config check` on a scratch init that loads the module passes.
  - Integration: in a `spike-rex-markdown` session, `rex do <init> --action md_open path=<sample.md>` returns a new block id, the block runs the chosen renderer (confirmed by `rex block capture`), and the invoking block keeps focus.
  - Integration: with a stub renderer chain (`fake-renderer.sh` that prints its argv), the captured pane text shows the expected argv, proving command building end to end without depending on a real renderer.
  - Integration: appending a line to the sample file while a `watchexec`-wrapped stub or `glow` runs updates the capture within 10 s.
  - Edge case: `renderer=glow` forces `glow` even when an earlier chain entry is installed; `renderer=nope` returns an error naming the valid names and opens no split.
  - Edge case: `md_open` with a path that does not exist returns an error and opens no split.
  - Edge case: `md_reopen` before any open reports "no previous file".
  - Error path: all renderers unavailable returns the skip list and opens no split.
  - Error path: a remote context returns the refusal message and writes no state file.
- **Verification:** the smoke script leaves zero sessions labelled `spike-rex-markdown` (`rex ls`), and nothing under `/tmp` or `~/.config/rex` was touched.

### U4. Documentation and prior-art record

- **Goal:** Write the README, DESIGN.md, and the init snippet so the module is usable and honest.
- **Requirements:** R11, R12; KTD1, KTD8.
- **Dependencies:** U1, U2, U3.
- **Files:** `README.md`, `docs/DESIGN.md`, `examples/init-snippet.lua`.
- **Approach:**
  - README: what it is, a three-line install into the user's own `init.lua`, the settings table, the three actions, the renderer chain with install hints via `mise` (pin `mddog` to the v1.4.0 tag; `mdfried` needs `font_family`), and a Verified/UNTESTED table (kitty painting on Linux clients, `rdxt` and `mddog` reload, `mddog` appearance).
  - DESIGN.md: architecture, KTDs in short form, the "Prior art and libraries" section with adopted and rejected items and reasons (see below), the overlap risk with `rdxt_open`, and the Swift explanation.
  - Prior art content: adopt `glow`, `mdfried`, `mdcat`, `bat`, `watchexec`, `rdxt`, `mddog` as runtime tools; adopt `rex.ui.pick` and `rex.exec` over custom UI; reject `glamour`, `pulldown-cmark`, `comrak`, and `notify` as direct dependencies (the tools above already embed them and the module is Lua); reject `frogmouth` as a default; reject `rexweb`, `rex-browser`, and `milo` as out of scope or macOS-only; note `rex-typst` and `rexpad` as prior art only.
- **Test expectation:** none -- documentation. Verification is a read-through checking that every UNTESTED claim in README matches the evidence labels in `~/.cache/rex-markdown/research.md`.
- **Verification:** each flag or option named in the docs appears in a `--help` capture or the Rex docs; DESIGN.md contains the exact heading "Prior art and libraries".

---

## Verification Contract

| Check | Command or method | Applies to |
|---|---|---|
| Pure unit tests | Lua 5.1-compatible interpreter installed through `mise`, run on `tests/core_test.lua`, with `TMPDIR=~/.cache/rex-markdown/tmp` | U1, U2 |
| Config validity | `rex config check <scratch init that loads lua/rex-markdown.lua>` | U1, U3 |
| Action smoke | `tests/rex/smoke.sh`: creates a `spike-rex-markdown` session (`--keep-open` when inspecting), runs `rex do <init> --action NAME k=v`, captures the block, then `rex session kill` | U3 |
| Doc accuracy | Manual read against `~/.cache/rex-markdown/help/*.txt` and the Rex docs | U4 |

Run installs and anything slow in the background and do not poll. Never run against the user's live sessions; never focus, move, or close a session the run did not create.

## Definition of Done

- Global: all four units complete; checks above pass or are recorded as UNTESTED with the reason; no edits outside `~/Code/rex-markdown` and `~/.cache/rex-markdown`; no remote, push, publish, or LICENSE; every commit subject starts with a Gitmoji and ends with the `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>` trailer.
- Per unit: U1 and U2 pass their pure scenarios; U3 passes the smoke script with sessions cleaned up; U4's README has the Verified/UNTESTED table and DESIGN.md has "Prior art and libraries".
- Cleanup: scratch scripts, abandoned experiments, and leftover `spike-rex-markdown` sessions are removed.
