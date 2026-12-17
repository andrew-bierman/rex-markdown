# rex-markdown

Show a Markdown file in a split beside your terminal in [Rex](https://www.superlogical.com/rex/), and keep it updated while the file changes.

## Why

Agents write plans and notes as Markdown. Reading raw Markdown in an editor, or a viewer in another window, breaks your flow. This opens the file in a pane next to the one you are working in and re-renders it on save. It is a small Lua module, not a renderer: it picks the first installed renderer from a list (`bun`, `glow`, `mdcat`, `bat`, `cat`, and others) and tells you which one ran and why the others were skipped.

## Install

You need:

- Rex `1.0.1` or later.
- At least one renderer. `cat` is always there. [glow](https://github.com/charmbracelet/glow) renders best.
- [ripgrep](https://github.com/BurntSushi/ripgrep) (`rg`) for `md_pick` and `md_open` without a path. Opening a named file works without it.
- [watchexec](https://github.com/watchexec/watchexec) for live reload with `glow`, `mdcat`, `bat` and `cat`. Without it the file opens and does not reload.

### With Amber (recommended)

Install with [Amber](https://github.com/rawnly/amber):

```sh
amber install andrew-bierman/rex-markdown
```

Add `rex-markdown` to your `~/.config/rex/init.lua`:

```lua
local amber = dofile(os.getenv("HOME") .. "/.local/share/rex/amber/amber.lua")
amber.setup({
  plugins = {
    {
      "andrew-bierman/rex-markdown",
      version = "^0.4.0",
      -- opts = { renderers = { "glow", "cat" } },
    },
  },
})
```

If you installed Amber with Homebrew, replace the `dofile` path with the path printed by `brew info amber-rex` (for example `/opt/homebrew/opt/amber-rex/libexec/amber.lua`). If your `init.lua` already loads `amber` earlier, omit the `local amber = ...` line.

Then verify and reload:

```sh
rex config check && rex config reload
```

<details>
<summary>Alternative: install.sh or manual install</summary>

One command installs the latest release into `~/.config/rex/plugins/rex-markdown` and prints the `init.lua` lines to add. It never edits `init.lua`:

```sh
curl -fsSL https://raw.githubusercontent.com/andrew-bierman/rex-markdown/main/install.sh | bash
```

Or, from a clone: `bash install.sh`. Re-running it updates the plugin. Pin a version with `REF=v0.1.0 bash install.sh`; use another Rex config directory with `REX_CONFIG_DIR=...`.

For a manual clone:

Install the picker, formatted view, and reload tools with mise:

```sh
mise use -g ripgrep glow watchexec
```

Clone the plugin where Rex can find it:

```sh
git clone https://github.com/andrew-bierman/rex-markdown ~/.config/rex/plugins/rex-markdown
```

To update later: `git -C ~/.config/rex/plugins/rex-markdown pull`, then `rex config reload`.

Add this to your `~/.config/rex/init.lua`. rex-markdown never edits that file for you.

```lua
local REX_MARKDOWN = os.getenv("HOME") .. "/.config/rex/plugins/rex-markdown"
package.path = REX_MARKDOWN .. "/lua/?.lua;" .. REX_MARKDOWN .. "/lua/?/init.lua;" .. package.path
require("rex-markdown").setup{}
```

Check it, then reload:

```sh
rex config check && rex config reload
```

`rex config check` validates your whole `init.lua` and should report 4 actions and no complaints. The actions only exist after the reload. If `rex do md_open` says `no action named md_open`, the snippet is missing or the reload did not run. Confirm with `rex actions | grep md_`. The `package.path` line is only needed because the plugin lives outside your config directory. `examples/init-snippet.lua` has the same lines with every setting listed.

</details>

## Quick start

From a pane in a repo with Markdown files:

```sh
rex do md_pick                          # pick a file from this directory
rex do md_open path=README.md           # open one file
rex do md_open path=README.md renderer=cat
rex do md_paste                         # render Markdown from the system clipboard
rex do md_paste text="# Quick note"     # render inline Markdown
```

A split opens to the right with the rendered file. Edit the file and the pane updates. Real output from a throwaway session, with `glow` and `watchexec`:

```text
$ rex do md_open path=notes.md
info: rex-markdown: opened notes.md with glow, reload on (watchexec)

   Release notes

  • fixed the picker
  • added  md_reopen

$ echo '- appended while open' >> notes.md     # a few seconds later, same pane:

   Release notes

  • fixed the picker
  • added  md_reopen
  • appended while open
```

If a renderer is missing or broken, the output says so and the next one in the chain runs. If the first line says `reload is off`, `watchexec` is missing or has no active version in mise (`mise use -g watchexec`).

## Actions

| Action | What it does |
| --- | --- |
| `md_open` | `rex do md_open path=docs/PLAN.md` opens that file. Without `path` it shows the picker. A relative path is resolved against the same directory the picker searches. `renderer=glow` forces one renderer for this call and never falls back. |
| `md_pick` | Picker over the Markdown files under the current directory, plans and top-level files first. Takes `renderer=`. |
| `md_reopen` | Opens the last file again. The name is kept in `~/.cache/rex-markdown/last`, so it survives `rex config reload`. Takes `renderer=`. |
| `md_paste` | Renders Markdown from `text=`, the system clipboard (`pbpaste` on macOS; `wl-paste`, `xclip`, or `xsel` on Linux), or an interactive input prompt (`prompt=true`, or automatically when the clipboard is empty). Writes a snapshot to `~/.cache/rex-markdown/pastes/paste-<timestamp>.md` (pruning older files past 20), updates `md_reopen` state, and opens it in a split without `watchexec`. Takes `text=`, `renderer=`, and `prompt=`. |

Each action opens a horizontal split to the right of the invoking pane at a 50% ratio and leaves focus where it was. Each call adds a split; rex-markdown does not replace or close an earlier one. The result of `rex do` names the renderer, whether reload is on, and every skipped renderer with its reason.

Bind them if you like ([Keyboard Shortcuts](https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts)):

```lua
rex.bind("alt+m", "md_pick")
rex.bind("alt+shift+m", "md_reopen")
```

An agent can run `rex do md_open path=/abs/path/to/plan.md` to put a file in front of you.

## Configuration

All settings are optional. `setup{}` rejects unknown keys and wrong types with an error that names the key.

| Setting | Default | Meaning |
| --- | --- | --- |
| `renderers` | `{ "bun", "glow", "mdfried", "mdcat", "bat", "cat" }` | Ordered chain. Your list replaces it. The first renderer that is installed and runs is used. `rdxt` and `mddog` are valid but opt-in, because neither was ever run here; add them to the list or force one with `renderer=NAME`. |
| `auto_reload` | `true` | Re-render when the file changes. See [Reload](#reload). |
| `glob` | `"*.md"` | Passed to `rg --files --follow -g` for the picker. Symlinked files are listed; `.gitignore`, `.ignore` and hidden files and directories are skipped (ripgrep defaults). The picker shows at most 2000 files and says so in its title when more match. |
| `root` | unset | Directory the picker searches. Default: the working directory of the program in the invoking pane, then the directory of the last opened file. There is no `$HOME` fallback: with none of those, the picker asks you to set `root`. Must be absolute or start with `~`. |
| `width` | unset | Columns. Passed only to a renderer whose `--help` documents a width flag: `glow -w`, `mdcat --columns`, `bat --terminal-width`. Ignored by `rdxt`, `mddog` and `mdfried`. `width = 0` reaches `glow` only, where it means "no wrapping". |
| `theme` | unset | Style name. Passed only to `glow -s` and `bat --theme`. `mdfried` reads its own config file. |
| `path_search` | `{}` | Extra directories searched first for renderer binaries. A leading `~` is expanded. |

Binaries are found in `path_search`, `~/.local/share/mise/shims`, `~/.local/bin`, `~/.cargo/bin`, `~/.bun/bin`, the Rex server's `PATH`, then `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin` and `/bin`. The server's `PATH` usually lacks tools installed with mise, which is why the shims directory is searched explicitly.

Each binary that is found is run once with `--version` or `-V` before it is chosen. A mise shim exists for any tool ever installed, even one with no active version, and running it fails; rex-markdown skips it and says so. If you see "is present but does not run", activate the tool with `mise use -g TOOL@VERSION`.

### Renderers

| Renderer | Install | Reload | Notes |
| --- | --- | --- | --- |
| `rdxt` | [travelingflwr/rex-doc](https://github.com/travelingflwr/rex-doc) release for Linux | Its own (polls every 400 ms, per its source) | Not installed here, so never run through rex-markdown. |
| `mddog` (binary `mdd`) | `mise use -g github:qu8n/mddog@v1.4.0` | Its own (file watcher, per its source) | Pin the tag: `@latest` resolved to 1.3.0, which has no Linux asset. Draws images, so it needs a terminal that paints kitty graphics. |
| `bun` | [bun.sh](https://bun.sh) (1.3+ with `Bun.markdown.ansi`) | Through `watchexec` | Uses `Bun.markdown.ansi`; opens in `less -R` when reload is off (or writes directly to stdout if `less` is absent). |
| `mdfried` | `mise use -g github:benjajaja/mdfried` | `--watch`, added when `auto_reload` is on | Skipped unless `font_family` is set in `~/.config/mdfried/config.toml`; otherwise its first run blocks on a font prompt. The name must match `fc-list` exactly. Headings are kitty images. |
| `glow` | `mise use -g glow` or your package manager | Through `watchexec` | Runs as a pager (`-p`) when nothing watches it. |
| `mdcat` | `mise use -g github:swsnr/mdcat` | Through `watchexec` | Detects Rex as plain ANSI, so no images. |
| `bat` | your package manager | Through `watchexec` | Highlights the raw Markdown. Not a renderer; a last resort. |
| `cat` | always present | Through `watchexec` | Prints the file. |

`frogmouth` is not an adapter: it has no reload and its mise install crashes on Python 3.14.

### Reload

The watcher runs inside the pane command, never in Lua, because Rex actions stop after 30 seconds. Renderers with their own reload (`rdxt`, `mddog`, `mdfried`) use it. Other renderers use `watchexec`, which normally watches the file's directory and filters by filename so saves by rename trigger a refresh. Install it with `mise use -g watchexec`.

When you open a symlink, `watchexec` watches its resolved target so edits to the target refresh the same pane. The renderer, open result, and `md_reopen` use the link pathname you opened. If the host cannot resolve the target, the watcher uses the opened pathname.

If `watchexec` is missing, the file still opens without reload and the notice says "reload is off" and why. Set `auto_reload = false` to skip the watcher on purpose.

## How it works

`md_open` checks the action runs on the local server, resolves a path (or shows a picker built from `rg --files`), picks the first usable renderer, builds its command, and opens a Rex split that runs it. Renderers are data (a table per tool), so adding one is adding a table. The module has no Markdown parser. The pure-Lua half is unit tested without Rex. The reasoning for each choice, and the tools that were rejected, is in [docs/DESIGN.md](docs/DESIGN.md).

## Limitations and what is untested

- **Local only.** The actions refuse when run against another Rex server, because the file listing, the renderers and the state file all live on the server's machine.
- **One split per call.** Opening a second file leaves the first pane open. Close it yourself.
- **The picker does not list gitignored or hidden files** because it uses `rg --files`. Open those with `path=`.
- **Only regular files open.** Directories, pipes and sockets are refused. Any extension is accepted by `path=`. Files over 5 MB open with a warning; huge-file behaviour (render time, re-render cost) is UNTESTED.
- **The pane width is not known to the server.** In a session with no window attached, a terminal reports 80x24, so set `width` explicitly if a renderer wraps badly.
- **Mise shims can still fail in the pane.** A mise shim can be chosen and then fail inside the pane (`mise ERROR ... is not a valid shim`) when no version is active. Activate the tool (`mise use -g glow@3`) or add its install directory to `path_search`.
- **Graphics renderers are unproven here.** Rex's terminal answers kitty graphics queries, but whether your client paints the pixels is not something this project could check. `renderer=glow` is the escape hatch.
- **No auto-install** of missing renderers and no layout settings; the split is fixed.
- **Rex is a preview** (`0.1.0-preview.22`). API names may change; every `rex.*` call in `lua/rex-markdown/init.lua` has a comment naming the docs section it relies on.
- **Tested headlessly on Linux and macOS.**

"Verified" below means observed in the headless `tests/rex/smoke.sh` and `tests/rex/minimal-path-e2e.sh` suites or the 44 tests in `tests/core_test.lua`. The macOS run used Rex preview.25 (API 24).

| Claim | Status | Evidence |
| --- | --- | --- |
| `setup{}` defaults, validation, argv building, renderer resolution, width and theme rules, file ordering, paste helpers | Verified | `tests/core_test.lua` (44 tests, pure Lua 5.1 and LuaJIT) |
| Module loads with `rex config check`, registers four actions, no warnings | Verified | smoke test |
| `md_open path=...` opens exactly one split, which runs the chosen renderer | Verified | smoke test, with a stub renderer and real `glow` |
| The invoking pane keeps focus; the split is horizontal at ratio 0.5 | Verified | smoke test, `rex session inspect` |
| Reload through `watchexec` after an append, a symlink target edit, or replace-by-rename | Verified | smoke test with the stub renderer, plus an append with real `glow` |
| A missing renderer, and a binary that is present but broken, are skipped and reported; the next renderer runs | Verified | smoke test |
| `renderer=NAME` forces one renderer; an unknown name, a missing file and an exhausted chain are errors that open nothing | Verified | smoke test |
| `md_reopen` reports "no previous file", then reopens the last file | Verified | smoke test |
| `md_pick` file listing, ordering and opening the choice | Verified, but with `rex.ui.pick` replaced by a stub that picks the first item | smoke test |
| The real picker UI in a Rex app (`rex.ui.pick`) | UNTESTED | `rex do` shows the question on every connected app, so it was not run against live apps |
| Refusal when the action runs against a remote host (`ctx.server`) | UNTESTED | Only the `is_remote` check is unit-tested; no remote host was available |
| Picker root comes from the invoking pane's working directory | Verified on macOS with Rex preview.25 (API 24) | Headless picker fixture selects and renders the file from that directory. Cancellation leaves the pane count and reopen state unchanged |
| `rdxt` as a renderer, including its reload | UNTESTED | Not installed here |
| `mddog` through rex-markdown: appearance and reload | UNTESTED | It stays running in a pane, but its output is image tiles; reload is read from its source only |
| `mdfried` through rex-markdown | UNTESTED | The adapter and `--watch` flag follow its `--help`; running it directly in a pane worked, through rex-markdown it was not run |
| `mdcat` and `bat` through rex-markdown | UNTESTED | Adapters follow `--help`; not run end-to-end when their mise shims have no active version |
| Kitty graphics painted by the Rex Linux client or the Mac app over tailscale | UNTESTED | The server's terminal accepts the protocol; no screenshot of a client was possible |
| Width in a visible pane, and `theme` values | UNTESTED | Flags follow `--help`; panes in the test session had no window attached |
| The keybinding examples | UNTESTED | |

## Development

```sh
mise install     # pinned watchexec and glow, used by the smoke test
mise run test    # pure-Lua unit tests (needs system lua5.1 or LuaJIT)
mise run check   # rex config check on a scratch init that loads this checkout
mise run test-install  # install.sh into a throwaway dir (needs only git)
mise run smoke   # Rex smoke tests in a throwaway session "rex-markdown-test"
```

The isolated smoke command is `bash tests/rex/smoke.sh` with Rex, Python 3.9+, ripgrep and jq on PATH. For SSD-backed scratch, create a short writable directory and set `TMPDIR` to it before running the smoke command. See [contributor checks](AGENTS.md) for the socket path budget. It uses a private Unix socket and temporary home. It verifies fixture session cleanup and checks that the socket refuses connections after shutdown. Watcher and real-renderer checks report skips if their tools are unavailable. CI runs the portable Lua suite. Planning notes from the first build are in [docs/history/](docs/history/). Rex docs this uses: [Custom Actions](https://www.superlogical.com/rex/docs/customize/actions), [Custom UI](https://www.superlogical.com/rex/docs/customize/custom-ui), [Lua API](https://www.superlogical.com/rex/docs/reference/lua), [Configuration File](https://www.superlogical.com/rex/docs/customize/config).

## Related projects

Other Rex plugins by the same author:

- [rex-ledger](https://github.com/andrew-bierman/rex-ledger): an activity ledger of the commands run in each pane.
- [rex-composer](https://github.com/andrew-bierman/rex-composer): a multi-line command composer in a split.
- [rex-blocks](https://github.com/andrew-bierman/rex-blocks): keyboard-driven command blocks over ledger data.
- [rex-status](https://github.com/andrew-bierman/rex-status): progress and state markers for long-running tools in your tab.
- [rex-worktree-ops](https://github.com/andrew-bierman/rex-worktree-ops): per-worktree runtime isolation (ports, databases).
- [rex-fleet](https://github.com/andrew-bierman/rex-fleet): run one command on many Rex hosts.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE). Forks are welcome; derivative works must remain open source under the same license.
