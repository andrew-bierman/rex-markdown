# Reference

## Actions

| Action | What it does |
| --- | --- |
| `md_open` | `rex do md_open path=docs/PLAN.md` opens that file. Without `path` it shows the picker. A relative path is resolved against `root`, or else the working directory of the program in the invoking pane. If neither is known, the action fails. `renderer=glow` forces one renderer for this call and never falls back. `placement=panel` or `placement=split` overrides where it opens. |
| `md_pick` | Picker over the Markdown files under the current directory, plans and top-level files first. Takes `renderer=` and `placement=`. |
| `md_reopen` | Opens the last file again. The name is kept in `~/.cache/rex-markdown/last`, so it survives `rex config reload`. Takes `renderer=` and `placement=`. |
| `md_paste` | Renders Markdown from `text=`, the system clipboard (`pbpaste` on macOS; `wl-paste`, `xclip`, or `xsel` on Linux), or an interactive input prompt (`prompt=true`, or automatically when the clipboard is empty). Writes a snapshot to `~/.cache/rex-markdown/pastes/paste-<timestamp>.md` (pruning older files past 20), updates `md_reopen` state, and opens it in a split without `watchexec`. Takes `text=`, `renderer=`, `prompt=`, and `placement=`. |

By default each action opens a horizontal split to the right of the invoking pane at a 50% ratio and leaves focus where it was. The `pixel` renderer, or `placement=panel`, opens a focused floating panel instead. Each call adds a split or panel; `rex-markdown` does not replace or close an earlier one. The result of `rex do` names the renderer, whether reload is on, and every skipped renderer with its reason.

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
| `glob` | `"*.md"` | ripgrep glob for the picker (`rg --files --follow`). Symlinked files are listed; `.gitignore`, `.ignore` and hidden files and directories are skipped (ripgrep defaults); a glob whose file name starts with `.` lists hidden files. Your ripgrep config file (`RIPGREP_CONFIG_PATH`) is not used. The picker shows at most 2000 files, fewer when their paths are very long, and says so in its title when more match. |
| `root` | unset | Directory the picker searches. Default: the working directory of the program in the invoking pane, then the directory of the last opened file. There is no `$HOME` fallback: with none of those, the picker asks you to set `root`. Must be absolute or start with `~`. |
| `width` | unset | Columns. Passed only to a renderer whose `--help` documents a width flag: `glow -w`, `mdcat --columns`, `bat --terminal-width`. `bun` wraps at this width too, or at the pane width when unset. Ignored by `rdxt`, `mddog` and `mdfried`. `width = 0` reaches `glow` only, where it means "no wrapping". |
| `theme` | unset | Style name. Passed only to `glow -s`, `bat --theme` and `pixel`. `mdfried` reads its own config file. |
| `path_search` | `{}` | Extra directories searched first for renderer binaries. A leading `~` is expanded. Relative directories are ignored, here and in `PATH`. |

| `renderer` | `"tui"` | `"tui"` uses the `renderers` chain. `"pixel"` opens the `rex-markdown-pixel` GUI viewer and fails if it cannot start. `"auto"` tries `pixel`, then the chain. |
| `bin` | unset | Path or name of the `rex-markdown-pixel` binary. A leading `~` is expanded. |
| `transparent` | `true` | Transparent window for `pixel`. |
| `placement` | `"auto"` | `"split"`, `"panel"`, or `"auto"`: a panel for `pixel` and a split for everything else. |
| `panel_bounds` | `{ 0.1, 0.06, 0.8, 0.88 }` | Panel position and size as `{ x, y, w, h }` fractions of the window. |

Binaries are found in `path_search`, `~/.local/share/mise/shims`, `~/.local/bin`, `~/.cargo/bin`, `~/.bun/bin`, the Rex server's `PATH`, then `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin` and `/bin`. The server's `PATH` usually lacks tools installed with mise, which is why the shims directory is searched explicitly.

Each binary that is found is run once with `--version` or `-V` before it is chosen. A mise shim exists for any tool ever installed, even one with no active version, and running it fails; `rex-markdown` skips it and says so. If you see "is present but does not run", activate the tool with `mise use -g TOOL@VERSION`.

## Renderers

| Renderer | Install | Reload | Notes |
| --- | --- | --- | --- |
| `rdxt` | [travelingflwr/rex-doc](https://github.com/travelingflwr/rex-doc) release for Linux | Its own (polls every 400 ms, per its source) | Not installed here, so never run through `rex-markdown`. |
| `mddog` (binary `mdd`) | `mise use -g github:qu8n/mddog@v1.4.0` | Its own (file watcher, per its source) | Pin the tag: `@latest` resolved to 1.3.0, which has no Linux asset. Draws images, so it needs a terminal that paints kitty graphics. |
| `bun` | [bun.sh](https://bun.sh) (1.3+ with `Bun.markdown.ansi`) | Through `watchexec` | Uses `Bun.markdown.ansi`; opens in `less -R` when reload is off (or writes directly to stdout if `less` is absent). Runs with `--config=/dev/null --env-file=/dev/null`, because Bun would otherwise run code configured by a `bunfig.toml` or `.env` beside the document. |
| `mdfried` | `mise use -g github:benjajaja/mdfried` | `--watch`, added when `auto_reload` is on | Skipped unless `font_family` is set in `~/.config/mdfried/config.toml`; otherwise its first run blocks on a font prompt. The name must match `fc-list` exactly. Headings are kitty images. |
| `glow` | `mise use -g glow` or your package manager | Through `watchexec` | Runs as a pager (`-p`) when nothing watches it, unless `$PAGER` (default `less`) is missing. |
| `mdcat` | `mise use -g github:swsnr/mdcat` | Through `watchexec` | Detects Rex as plain ANSI, so no images. |
| `bat` | your package manager | Through `watchexec` | Highlights the raw Markdown. Not a renderer; a last resort. |
| `cat` | always present | Through `watchexec` | Prints the file. |

`frogmouth` is not an adapter: it has no reload and its mise install crashes on Python 3.14.

## Reload

The watcher runs inside the pane command, never in Lua, because Rex actions stop after 30 seconds. Renderers with their own reload (`rdxt`, `mddog`, `mdfried`) use it. Other renderers use `watchexec`, which normally watches the file's directory and filters by filename so saves by rename trigger a refresh. Install it with `mise use -g watchexec`.

When you open a symlink, `watchexec` watches its resolved target so edits to the target refresh the same pane. The link is watched too, so pointing it at another file also refreshes once; reopen the file to follow later edits to the new target. The renderer, open result, and `md_reopen` use the link pathname you opened. If the host cannot resolve the target, the watcher uses the opened pathname.

If `watchexec` is missing, the file still opens without reload and the notice says "reload is off" and why. Set `auto_reload = false` to skip the watcher on purpose.

## How it works

`md_open` checks the action runs on the local server, resolves a path (or shows a picker built from `rg --files`), picks the first usable renderer, builds its command, and opens a Rex split that runs it. Renderers are data (a table per tool), so adding one is adding a table. The module has no Markdown parser. The pure-Lua half is unit tested without Rex. The reasoning for each choice, and the tools that were rejected, is in [DESIGN.md](DESIGN.md).
