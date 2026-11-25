# rex-markdown

Read your repo's Markdown (plans, `AGENTS.md`, README, design docs) in a pane beside your terminal in
[Rex](https://www.superlogical.com/rex/), and watch it update while an agent edits it.

rex-markdown is a small Lua module, not a renderer. It picks the first usable renderer from an ordered chain, opens
it in a split, and keeps it live-reloading. If your preferred renderer is missing, it uses the next one and
tells you which one ran and why the others were skipped.

Status: built and checked on one Linux machine against `rex 0.1.0-preview.22`. See [Verified and
UNTESTED](#verified-and-untested) before relying on any part of it.

## Install

rex-markdown never edits your `init.lua`. You add three lines to your own, with `REX_MARKDOWN` set to wherever you cloned
this repository:

```lua
local REX_MARKDOWN = os.getenv("HOME") .. "/Code/rex-markdown"
package.path = REX_MARKDOWN .. "/lua/?.lua;" .. REX_MARKDOWN .. "/lua/?/init.lua;" .. package.path
require("rex-markdown").setup{}
```

Then `rex config check`, and `rex config reload` when the check is clean. `examples/init-snippet.lua` has the
same lines with every setting listed. `require` itself comes from Rex ([Configuration File, "Splitting
Configuration"](https://www.superlogical.com/rex/docs/customize/config.md)); the `package.path` line is needed
only because the module lives outside your config directory.

You also need at least one renderer. `cat` is on every Unix; it is probed by reading `/dev/null`, not `--version`, which BSD and macOS `cat` lack. Only GNU coreutils `cat` was checked here.

## Actions

| Action | What it does |
| --- | --- |
| `md_open` | `rex do md_open path=docs/PLAN.md` opens that file. Without `path` it shows the picker. A relative path is resolved against the same directory the picker searches. `renderer=glow` forces one renderer for this call and never falls back. |
| `md_pick` | Picker over the Markdown files under the current directory, plans and top-level files first. Takes `renderer=`. |
| `md_reopen` | Opens the last file again. The name is kept in `~/.cache/rex-markdown/last`, so it survives `rex config reload`. Takes `renderer=`. |

Each action opens a horizontal split to the right of the invoking pane at a 50% ratio and leaves focus where it
was. Each call adds a split; rex-markdown does not replace or close an earlier one. The result of `rex do` names the
renderer, whether reload is on, and every skipped renderer with its reason.

Bind them if you like ([Keyboard Shortcuts](https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts.md)):

```lua
rex.bind("alt+m", "md_pick")
rex.bind("alt+shift+m", "md_reopen")
```

An agent can run `rex do md_open path=/abs/path/to/plan.md` to put a file in front of you.

## Settings

All optional. `setup{}` rejects unknown keys and wrong types with an error that names the key.

| Setting | Default | Meaning |
| --- | --- | --- |
| `renderers` | `{ "glow", "mdfried", "mdcat", "bat", "cat" }` | Ordered chain. Your list replaces it. The first renderer that is installed and runs is used. `rdxt` and `mddog` are valid but opt-in, because neither was ever run here; add them to the list or force one with `renderer=NAME`. |
| `auto_reload` | `true` | Re-render when the file changes. See [Reload](#reload). |
| `glob` | `"*.md"` | Passed to `rg --files --follow -g` for the picker. Symlinked files are listed; `.gitignore`, `.ignore` and hidden files and directories are skipped (ripgrep defaults). The picker shows at most 2000 files and says so in its title when more match. |
| `root` | unset | Directory the picker searches. Default: the working directory of the program in the invoking pane, then the directory of the last opened file. There is no `$HOME` fallback: with none of those, the picker asks you to set `root`. Must be absolute or start with `~`. |
| `width` | unset | Columns. Passed only to a renderer whose `--help` documents a width flag: `glow -w`, `mdcat --columns`, `bat --terminal-width`. Ignored by `rdxt`, `mddog` and `mdfried`. `width = 0` reaches `glow` only, where it means "no wrapping". |
| `theme` | unset | Style name. Passed only to `glow -s` and `bat --theme`. `mdfried` reads its own config file. |
| `path_search` | `{}` | Extra directories searched first for renderer binaries. A leading `~` is expanded. |

Binaries are found in `path_search`, `~/.local/share/mise/shims`, `~/.local/bin`, `~/.cargo/bin`, the Rex
server's `PATH`, then `/usr/local/bin`, `/usr/bin` and `/bin`. The server's `PATH` usually lacks tools
installed with mise, which is why the shims directory is searched explicitly.

Each binary that is found is run once with `--version` or `-V` before it is chosen. A mise shim exists for any
tool ever installed, even one with no active version, and running it fails; rex-markdown skips it and says so. If
you see "is present but does not run", activate the tool with `mise use -g TOOL@VERSION`.

## Renderers

| Renderer | Install | Reload | Notes |
| --- | --- | --- | --- |
| `rdxt` | [travelingflwr/rex-doc](https://github.com/travelingflwr/rex-doc) release for Linux | Its own (polls every 400 ms, per its source) | Not installed here, so never run through rex-markdown. |
| `mddog` (binary `mdd`) | `mise use -g github:qu8n/mddog@v1.4.0` | Its own (file watcher, per its source) | Pin the tag: `@latest` resolved to 1.3.0, which has no Linux asset. Draws images, so it needs a terminal that paints kitty graphics. |
| `mdfried` | `mise use -g github:benjajaja/mdfried` | `--watch`, added when `auto_reload` is on | Skipped unless `font_family` is set in `~/.config/mdfried/config.toml`; otherwise its first run blocks on a font prompt. The name must match `fc-list` exactly. Headings are kitty images. |
| `glow` | `mise use -g glow` or your package manager | Through `watchexec` | Runs as a pager (`-p`) when nothing watches it. |
| `mdcat` | `mise use -g github:swsnr/mdcat` | Through `watchexec` | Detects Rex as plain ANSI, so no images. |
| `bat` | your package manager | Through `watchexec` | Highlights the raw Markdown. Not a renderer; a last resort. |
| `cat` | always present | Through `watchexec` | Prints the file. |

`frogmouth` is not an adapter: it has no reload and its mise install crashes on Python 3.14. The reasoning for
every adopted and rejected tool is in [docs/DESIGN.md](docs/DESIGN.md#prior-art-and-libraries).

### Reload

The watcher runs inside the pane command, never in Lua, because Rex actions stop after 30 seconds. Renderers
with their own reload (`rdxt`, `mddog`, `mdfried`) use it. Everything else is wrapped as
`watchexec -W DIR -f NAME --ignore-nothing -c -r -- RENDERER ARGS FILE`. Install it with
`mise use -g watchexec`.

If `watchexec` is missing, the file still opens without reload and the notice says "reload is off" and why.
Set `auto_reload = false` to skip the watcher on purpose.

## Honest limits

- **Local only.** The actions refuse when run against another Rex server, because the file listing, the
  renderers and the state file all live on the server's machine.
- **One split per call.** Opening a second file leaves the first pane open. Close it yourself.
- **The picker does not list gitignored or hidden files** because it uses `rg --files`. Open those with `path=`.
- **Only regular files open.** Directories, pipes and sockets are refused. Any extension is accepted by `path=`. Files over 5 MB open with a warning; huge-file behaviour (render time, re-render cost) is UNTESTED.
- **The pane width is not known to the server.** In a session with no window attached, a terminal reports
  80x24, so `width` should be set explicitly if a renderer wraps badly.
- **Graphics renderers are unproven here.** Rex's terminal answers kitty graphics queries, but whether your
  client paints the pixels is not something this project could check. `renderer=glow` is the escape hatch.
- **No auto-install** of missing renderers and no layout settings; the split is fixed.
- **Rex is a preview** (`0.1.0-preview.22`). API names may change; every `rex.*` call in
  `lua/rex-markdown/init.lua` has a comment naming the docs section it relies on.
- No `LICENSE` file yet; the licence has not been chosen.

## Verified and UNTESTED

"Verified" means observed on this machine (Linux, Rex `0.1.0-preview.22`) by `tests/rex/smoke.sh` in a
throwaway session labelled `spike-rex-markdown`, or by `tests/core_test.lua`. Everything else is UNTESTED.

| Claim | Status | Evidence |
| --- | --- | --- |
| `setup{}` defaults, validation, argv building, renderer resolution, width and theme rules, file ordering | Verified | `tests/core_test.lua` (36 tests, pure Lua 5.1 and LuaJIT) |
| Module loads with `rex config check`, registers three actions, no warnings | Verified | smoke test |
| `md_open path=...` opens exactly one split, which runs the chosen renderer | Verified | smoke test, with a stub renderer and real `glow` |
| The invoking pane keeps focus; the split is horizontal at ratio 0.5 | Verified | smoke test, `rex session inspect` |
| Reload through `watchexec` after an append, and after replace-by-rename | Verified | smoke test, stub renderer and real `glow` |
| A missing renderer, and a binary that is present but broken, are skipped and reported; the next renderer runs | Verified | smoke test |
| `renderer=NAME` forces one renderer; an unknown name, a missing file and an exhausted chain are errors that open nothing | Verified | smoke test |
| `md_reopen` reports "no previous file", then reopens the last file | Verified | smoke test |
| `md_pick` file listing, ordering and opening the choice | Verified, but with `rex.ui.pick` replaced by a stub that picks the first item | smoke test |
| The real picker UI in a Rex app (`rex.ui.pick`) | UNTESTED | `rex do` shows the question on every connected app, so it was not run against live apps |
| Refusal when the action runs against a remote host (`ctx.server`) | UNTESTED | Only the `is_remote` check is unit-tested; no remote host was available |
| Picker root taken from the invoking pane's working directory | UNTESTED | The field was absent in a throwaway session, so only the fallbacks ran |
| `rdxt` as a renderer, including its reload | UNTESTED | Not installed here |
| `mddog` through rex-markdown: appearance and reload | UNTESTED | It stays running in a pane, but its output is image tiles; reload is read from its source only |
| `mdfried` through rex-markdown | UNTESTED | The adapter and `--watch` flag follow its `--help`; running it directly in a pane worked, through rex-markdown it was not run |
| `mdcat` and `bat` through rex-markdown | UNTESTED | Adapters follow `--help`; `mdcat` and `watchexec` mise shims on this machine have no active version, so rex-markdown skipped them |
| Kitty graphics painted by the Rex Linux client or the Mac app over tailscale | UNTESTED | The server's terminal accepts the protocol; no screenshot of a client was possible |
| Width in a visible pane, and `theme` values | UNTESTED | Flags follow `--help`; panes in the test session had no window attached |
| The keybinding examples | UNTESTED | |

## Development

```sh
mise run test    # pure-Lua unit tests
mise run check   # rex config check on examples/init-snippet.lua
mise run smoke   # Rex smoke tests, throwaway session "spike-rex-markdown"
```

`mise install` fetches the pinned `watchexec` and `glow` the smoke test uses. The unit tests need only a system
Lua 5.1 or LuaJIT. Scratch output goes under `~/.cache/rex-markdown`, never `/tmp`.

## Rex docs used

- [Custom Actions](https://www.superlogical.com/rex/docs/customize/actions.md): `rex.action`, `args`, `ctx`, errors, `rex do NAME k=v`, "Trying an Action Before Reloading".
- [Custom UI](https://www.superlogical.com/rex/docs/customize/custom-ui.md): `rex.ui.pick`.
- [Lua API reference](https://www.superlogical.com/rex/docs/reference/lua.md): `rex.session.new_split`, `rex.layout.block`, terminal options, `rex.block.call`, `rex.exec`, `rex.log`, `ctx.server`.
- [Lua Scripts](https://www.superlogical.com/rex/docs/automate/lua-scripts.md): "Example: Run Tests in a Split".
- [Configuration File](https://www.superlogical.com/rex/docs/customize/config.md): `require`, "Execution Model", `rex config check`.
- [Keyboard Shortcuts](https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts.md): `rex.bind`.

More background, prior art and the reasoning behind each choice: [docs/DESIGN.md](docs/DESIGN.md).

## License

GPL-3.0-only (SPDX: `GPL-3.0-only`). See [LICENSE](LICENSE).
