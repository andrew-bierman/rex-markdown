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

## Docs

- Actions, renderer order, configuration, and reload: [docs/REFERENCE.md](docs/REFERENCE.md)
- Known limits: [docs/LIMITATIONS.md](docs/LIMITATIONS.md)
- Verification matrix: [docs/VERIFICATION.md](docs/VERIFICATION.md)
- Design notes: [docs/DESIGN.md](docs/DESIGN.md)
- Development and tests: [CONTRIBUTING.md](CONTRIBUTING.md)

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
