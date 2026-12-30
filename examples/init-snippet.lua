-- Example: what you add to your own ~/.config/rex/init.lua. rex-markdown never edits that file for you.
--
-- Rex's `require` finds Lua files beside init.lua (Rex docs, Configuration File, "Splitting
-- Configuration"). The module lives elsewhere, so put its lua/ directory on package.path first.
-- Change REX_MARKDOWN if you cloned the repository somewhere else.
local REX_MARKDOWN = os.getenv("HOME") .. "/.config/rex/plugins/rex-markdown"
package.path = REX_MARKDOWN .. "/lua/?.lua;" .. REX_MARKDOWN .. "/lua/?/init.lua;" .. package.path

require("rex-markdown").setup{
  -- Every setting is optional. These are the defaults; nil means unset.
  -- renderers   = { "bun", "glow", "mdfried", "mdcat", "bat", "cat" },
  -- auto_reload = true,
  -- glob        = "*.md",
  -- root        = nil,      -- directory the picker searches; default is the pane's working directory
  -- width       = nil,      -- columns, passed only to renderers with a documented width flag
  -- theme       = nil,      -- style name, passed only to glow (-s), bat (--theme) and pixel (--theme)
  -- path_search = {},       -- extra directories to look for renderer binaries

  -- The optional GUI viewer, rex-markdown-pixel (README, "Pixel viewer"):
  -- renderer     = "tui",   -- "tui" uses `renderers`; "pixel" opens the viewer; "auto" tries it, then `renderers`
  -- bin          = nil,     -- path or name of the viewer binary; default is "rex-markdown-pixel"
  -- transparent  = true,    -- transparent viewer window
  -- placement    = "auto",  -- "split", "panel", or "auto": a panel for pixel, a split for the rest
  -- panel_bounds = { 0.1, 0.06, 0.8, 0.88 },  -- panel x, y, width, height as fractions of the window
}

-- Optional keybindings (Rex docs, Keyboard Shortcuts):
-- rex.bind("alt+m", "md_pick")
-- rex.bind("alt+shift+m", "md_reopen")
