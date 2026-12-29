# rex-markdown

Show a Markdown file in a split beside your terminal in [Rex](https://www.superlogical.com/rex/) and keep it updated while the file changes.

Agents write plans and notes as Markdown. This opens the file next to the pane you're working in and re-renders it on save. It's a small Lua module, not a renderer: it picks the first renderer you have installed (`bun`, `glow`, `mdcat`, `bat`, `cat` and others) and tells you which one ran.

![rex-markdown rendering a Markdown file in a Rex split](docs/screenshot.png)

## Install

Needs Rex `1.0.1+` and any renderer (`cat` always works; [glow](https://github.com/charmbracelet/glow) looks best). Optional: [ripgrep](https://github.com/BurntSushi/ripgrep) (`rg`) for `md_pick` and `md_open` without a path, [watchexec](https://github.com/watchexec/watchexec) for live reload.

### With Amber (recommended)

Add `rex-markdown` to `~/.config/rex/init.lua` for [Amber](https://github.com/rawnly/amber):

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

If you installed Amber with Homebrew, replace the `dofile` path with the path printed by `brew info amber-rex` (for example `/opt/homebrew/opt/amber-rex/libexec/amber.lua`). If your `init.lua` already loads `amber`, omit the `local amber = ...` line.

Reload Rex so Amber reads the plugin list, install the plugin, and check the config:

```sh
rex config reload
amber install andrew-bierman/rex-markdown
rex config check
```

<details>
<summary>Alternative: install.sh or manual install</summary>

```sh
curl -fsSL https://raw.githubusercontent.com/andrew-bierman/rex-markdown/main/install.sh | bash
```

Or from a clone: `git clone https://github.com/andrew-bierman/rex-markdown ~/.config/rex/plugins/rex-markdown`, then add it to `package.path` in `~/.config/rex/init.lua` and call `require("rex-markdown").setup{}`.

</details>

## Try it

From a pane in a repo with Markdown files:

```sh
rex do md_pick                          # pick a file from this directory
rex do md_open path=README.md           # open one file
rex do md_open path=README.md renderer=cat
rex do md_paste                         # render Markdown from the system clipboard
rex do md_paste text="# Quick note"     # render inline Markdown
```

A split opens to the right with the rendered file. Edit the file and the pane updates. Example output with `glow` and `watchexec`:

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

## Pixel viewer (optional GUI)

`rex-markdown-pixel` renders the file as a web page inside Rex instead of as terminal text. It is a separate program that you build from a clone of this repo with [mise](https://mise.jdx.dev) and [Bun](https://bun.sh):

```sh
mise run pixel-install       # build, then install into ~/.local/bin
rex-markdown-pixel setup     # once: install the GUI runtime (needs bun and node)
```

If your shell cannot find `rex-markdown-pixel`, run it as `~/.local/bin/rex-markdown-pixel`. Rex looks there either way.

`pixel-install` copies two files, `rex-markdown-pixel` and `pixel-app.js`. Keep them in the same directory. To install somewhere else, set `REX_MARKDOWN_BIN_DIR` and point the `bin` setting at the binary there. `setup` installs `@zenbu-labs/pixel` under `~/.local/share/rex-pixel`.

Turn it on for every file in `init.lua`, or for one call:

```lua
require("rex-markdown").setup{ renderer = "auto" }
```

```sh
rex do md_open path=README.md renderer=pixel
```

`auto` falls back to the terminal renderers when the viewer or its runtime is missing; `pixel` fails and says why.

- **Window:** it opens in a focused floating panel. `placement=split` opens a split instead, and the `panel_bounds` setting moves or resizes the panel. Ctrl+Q quits the viewer.
- **Themes:** `auto` (follows the terminal's colors), `dark`, `light`, `tokyo-night`, `catppuccin-mocha`, `gruvbox-dark`, `nord`, `rose-pine`, `solarized-dark`, `github-light`. Use the `theme` setting or `--theme NAME`; any other name acts as `auto`. The `theme` setting also reaches `glow` and `bat`, which have their own names.
- **Images:** image files load only from the document's directory or below it. Remote images are blocked.
- **Any browser:** `rex-markdown-pixel serve README.md` prints JSON with a `127.0.0.1` URL to open. The URL contains the access token for that server.

## Docs

- Actions, renderer order, configuration, and reload: [docs/REFERENCE.md](docs/REFERENCE.md)
- Known limits: [docs/LIMITATIONS.md](docs/LIMITATIONS.md)
- Verification matrix: [docs/VERIFICATION.md](docs/VERIFICATION.md)
- Design notes: [docs/DESIGN.md](docs/DESIGN.md)
- Development and tests: [CONTRIBUTING.md](CONTRIBUTING.md)

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
