# rex-markdown design

rex-markdown is one Lua module for Rex. It adds a Markdown picker, opens the chosen file in a split beside the
current pane, and keeps it live-reloading while an agent edits it. It does not render Markdown. Every
rendering concern goes to an existing, maintained tool, and the module only chooses, builds a command and
opens a split.

Evidence labels used below: **confirmed** means observed on this machine against a real Rex server
(`rex 0.1.0-preview.22`, Linux); **source** means read in a project's repository or docs only; **untested**
means not observed.

## Why a pane can only show a terminal

A Rex block is a terminal. There is no way to put HTML, an image widget or a native view in a pane through
the Lua API, and the docs describe one block creator for shells and two others for onboarding and tunnels.
So "show Markdown" means "run a program in a terminal block that draws Markdown". That is all rex-markdown does.

This is also why the neighbouring Rex projects contain Swift. `rexweb` (acoyfellow/rexweb) is a macOS app
that follows the layout read from Rex's API and floats a real WebKit window over a pane. `rex-browser` in
amichaelyu/rex-extensions is the same family of trick, painting WebKit snapshots into a pane with kitty
graphics. Both are macOS-only native code rather than a plugin API, and neither runs on Linux, so they are
out of scope here.

## Architecture

```text
rex do md_open / md_pick / md_reopen
  -> refuse when the action runs against another server
  -> a path was given? use it. Otherwise rg --files filtered by GLOB, then rex.ui.pick
  -> resolve a renderer: first usable one in the chain (or the one named by renderer=)
  -> build argv, wrapped in watchexec when the renderer has no reload of its own
  -> rex.session.new_split with a terminal block that runs it
  -> remember the file under ~/.cache/rex-markdown/last, report which renderer ran and what was skipped
```

`lua/rex-markdown/init.lua` has two layers in one file. The top half is pure Lua: settings, the adapter table, the
command builder and renderer resolution. It never touches the global `rex`, so `tests/core_test.lua` runs it
under a stock Lua 5.1. The bottom half registers the actions and is the only code that calls Rex.

### Decisions

- **Orchestrate, do not render.** The user asked for existing libraries over hand-rolled code. `rdxt`,
  `mddog`, `mdfried`, `glow`, `mdcat` and `bat` already render, and the module has no Markdown parser.
- **Adapters are data.** Each renderer is a table: binary, a cheap probe command, how it reloads, the flags it
  documents for width and theme. One builder turns an adapter, the settings and a path into an argv. Adding a
  renderer is adding a table.
- **The watcher lives in the pane command.** Actions die after 30 seconds and `rex.on` works only in `rex do`
  scripts, so Lua cannot watch a file. Reload is the renderer's own mode (`mdfried --watch`, `rdxt`, `mddog`
  according to their sources) or the whole command wrapped in `watchexec`.
- **`watchexec` watches the directory, not the file.** Its own help advises this because some editors replace
  the file on save, which a single-file watch can miss. The wrapper is
  `watchexec -W DIR -f NAME --shell=none --ignore-nothing -q -r -- /bin/sh -c 'CLEAR; exec "$@"' sh RENDERER ARGS FILE`.
  The command clears the screen itself because `watchexec -c` (2.8.0) can write its clear sequence after a
  fast renderer has printed, which leaves the pane blank after a save. `--ignore-nothing` keeps files in
  gitignored directories reloading. Glob characters in a file name are escaped; a name ending in a tab or newline falls back to `-w FILE`.
  Confirmed: appending to a file, and replacing it by rename, both re-render within 10 seconds.
- **`glow` is a pager only when nothing watches it.** Under `watchexec` it runs as `glow FILE` so the restart
  re-renders cleanly. Without reload it runs `glow -p FILE`, or `glow FILE` when the pager (`$PAGER`, else `less`) is missing:
  `glow -p` then prints only an error (confirmed with glow 3.0.0).
- **watchexec runs with `--shell=none`.** By default it joins the command into one string and runs it through a shell, so a file named `a;touch x.md` executed code (reproduced with watchexec 2.8.0). With `--shell=none` each argv element goes to execvp. A smoke case covers it.
- **Absolute binary paths, no shell.** The pane runs with `shell = "none"`, so `PATH` is the server's, which
  lacks mise installs. Binaries are found by looking in the `path_search` setting, the mise shims directory,
  `~/.local/bin`, `~/.cargo/bin`, the server `PATH`, and the usual system directories, using `io.open` and
  `os.getenv` (both confirmed available inside actions).
- **A found binary must also run.** Each candidate is run once with a cheap flag (`--version`, `-V`) before it
  is chosen. This matters: a mise shim exists for any tool ever installed, and on this machine the shims for
  `mdd`, `mdfried`, `mdcat` and `watchexec` exist but fail with "No version is set". Without the probe rex-markdown
  would open a pane that prints an error. With it, the renderer is skipped and the notice says why.
- **`mdfried` is skipped without a configured font.** On first run it blocks on an interactive font prompt.
  With `font_family` set in `~/.config/mdfried/config.toml` it starts straight into the document.
- **Last file is a module variable plus a file.** Rex has no state API in its docs. `io.open` writes work in
  actions (confirmed) and `io.popen` is disabled (confirmed), so the file lives under `~/.cache/rex-markdown/`, which
  is the only place the module writes.
- **Graphics renderers stay in the chain, behind a text fallback.** Rex's terminal accepts kitty graphics
  queries (confirmed), but whether the clients attached here paint pixels is untested.
  `renderer=glow` on any call forces a text renderer.

## Prior art and libraries

The rule for this project: prefer an existing maintained tool over code written here, and say what was
rejected and why.

### Adopted as runtime tools (optional, skipped when absent)

| Tool | Role | Why |
| --- | --- | --- |
| `glow` (Charm) | Text renderer, reload through `watchexec` | Maintained, installed as a system package here, `-p`, `-w` and `-s` confirmed in `--help`, rendered in a Rex pane (confirmed), re-rendered under `watchexec` within 3 s (confirmed). |
| `mdfried` | Renderer with kitty-graphics headings, built-in `--watch` | Auto-detects kitty in Rex and draws headings as placeholder cells (confirmed), `--watch` reloads within 3 s (confirmed). Needs `font_family` configured. |
| `mdcat` | Text renderer | Renders in a pane (confirmed); detects the terminal as plain ANSI inside Rex, so no images. No reload, so it is wrapped in `watchexec`. |
| `bat` | Last-resort raw Markdown with syntax highlighting | Not a renderer. Only there so something opens. |
| `watchexec` | Reload for renderers without it | Confirmed inside a Rex pane. Installable with `mise`. Replaces a hand-rolled `inotifywait` loop. |
| `rdxt` (travelingflwr/rex-doc) | Optional adapter, opt-in (not in the default chain) | Go TUI reader with 400 ms poll reload (source), Linux builds exist. Not installed or run here. |
| `mddog` (`mdd`, qu8n/mddog) | Optional adapter | Rust viewer drawing kitty-graphics tiles with notify-based reload (source), and its UAT doc lists Rex as working. Appearance and reload are untested here. Pin the `v1.4.0` tag in mise: `@latest` resolved 1.3.0 with no Linux asset. |
| `rex.ui.pick`, `rex.exec` | Picker and file listing | Built into Rex. No custom UI, no shell scripts. |
| `rg` | File listing for the picker | Respects `.gitignore`, fast, already a dependency of most setups. |

### Rejected, with reasons

| Candidate | Decision | Reason |
| --- | --- | --- |
| Charm `glamour` | Not a direct dependency | It is the library inside `glow`. Using it means writing Go; the module is Lua and `glow` already is the maintained wrapper. |
| `pulldown-cmark`, `comrak` | Not a direct dependency | Parsers in Rust. `mdcat`, `mddog` and `mdfried` already embed this class of parser. A parser here would only enable a renderer nobody asked for. |
| `notify` (Rust file watching) | Not a direct dependency | Embedded in `mddog` and `watchexec`. Lua cannot watch files in an action anyway. |
| `frogmouth` | Not in the default chain | No reload (confirmed: an appended line did not appear). Its `pipx` install through mise crashes on Python 3.14; it works only as `uvx --python 3.12 --from frogmouth==0.9.2 frogmouth FILE`. Not an adapter. |
| `inotifywait` loop | Rejected | Hand-rolled shell where `watchexec` is installable. |
| `rexweb`, `rex-browser` | Out of scope | macOS Swift apps overlaying WebKit on a pane. Not portable, not a plugin API. |
| `milo` (mcc0x/milo) | Out of scope | macOS-only Git workspace with its own reader. Not a plug point. |
| `rex-typst`, `rexpad` | Prior art only | Typst preview and an agent checklist, both drawn with kitty graphics. Not general Markdown. Useful for the "Lua module plus a binary in a pane" shape. |
| Executable block plugins (`--block-dir`) | Not used | The docs name the flags but not the protocol, and `block_creator.list` shows only onboarding, terminal and tunnel creators. |

### Overlap with `rdxt_open`, the main risk

`rdxt` already ships a Rex action, `rdxt_open`, that runs `rdxt list --json` through `rex.ui.pick` and opens
the result in a split or float. If you only want `rdxt`, rex-markdown adds little. What it adds is: renderer
fallbacks across several tools, one settings table (width, theme, glob, reload), a path argument so an agent
can run `rex do md_open path=...`, a per-call `renderer=` override, and `md_reopen`. rex-markdown also never edits
your `init.lua`; `rdxt setup` does. It can use `rdxt` as its first renderer, so the two are complementary.

## Renderer facts used by the adapters

Flags below come from each tool's `--help`, read through `mise x` (the shims on the shared PATH have no active version), for glow, mdfried, mdcat, bat and mddog. The `rdxt` row is source only, not run: `rdxt` is not installed here, so its command shape, probe and version come from its source and README.

| Renderer | Command shapes | Notes |
| --- | --- | --- |
| glow 3.0.0 | `glow -p [-w N] [-s STYLE] FILE`, or `glow [-w N] [-s STYLE] FILE` under `watchexec` | `-w 0` disables wrapping, so width 0 is passed. |
| mdfried 0.22.8 | `mdfried [--watch] FILE` | Theme comes from its own config file, so `theme` is ignored. |
| mdcat 2.7.1 | `mdcat [--columns N] FILE` | No theme flag. |
| bat 0.26.1 | `bat --paging=never -l markdown [--terminal-width N] [--theme T] FILE` | |
| mddog 1.4.0 | `mdd FILE` | `--help` lists only `-h` and `-V`, so width and theme are ignored. |
| rdxt 0.4.2 (source only, not run) | `rdxt FILE` | From the README and source. `-w` exists only in its `--print` mode, so width is ignored. Opt-in, not in the default chain. |
| cat | `cat FILE` | Last resort so something opens. Probed with `cat /dev/null` because BSD, macOS and busybox cat have no `--version`. |

## Split recipe (confirmed)

```lua
rex.session.new_split{
  anchor_id = ctx.block_id, direction = "horizontal", side = "after", ratio = 0.5, focus = false,
  layout = rex.layout.block{
    flavor = "com.superlogical.terminal.shell", label = "md",
    options = { shell = "none", cwd = dirname, command = argv, exit = { on_completion = false } },
  },
}
```

Terminal options are `args, command, cwd, exit, initial_input, interactive, login, path_prepend, shell, size,
theme`. There is no `env`; wrap with `env K=V` if a renderer ever needs one. After a call, `rex session inspect`
shows the original block still focused and a horizontal split at ratio 0.5.

## Known gaps

- Each open adds a split. Replacing an earlier rex-markdown pane needs a block-close or send-input API that this
  design has not verified.
- Local only. `rex.exec`, `io.open` and the renderers all run on the Rex server's machine, so the actions
  refuse when `ctx.server` is set.
- The picker lists files `rg --files` returns, so gitignored Markdown is not listed; open it with `path=`.
- Whether kitty graphics are painted by the Linux and Mac clients is unknown from the server side.
