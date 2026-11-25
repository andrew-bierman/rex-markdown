-- Example: what you add to your own ~/.config/rex/init.lua. rex-markdown never edits that file for you.
--
-- Rex's `require` finds Lua files beside init.lua (Rex docs, Configuration File, "Splitting
-- Configuration"). The module lives elsewhere, so put its lua/ directory on package.path first.
-- Change REX_MARKDOWN if you cloned the repository somewhere else.
local REX_MARKDOWN = os.getenv("HOME") .. "/.config/rex/plugins/rex-markdown"
package.path = REX_MARKDOWN .. "/lua/?.lua;" .. REX_MARKDOWN .. "/lua/?/init.lua;" .. package.path

require("rex-markdown").setup{
  -- Every setting is optional. These are the defaults, except width and theme, which are unset.
  -- renderers   = { "rdxt", "mddog", "mdfried", "glow", "mdcat", "bat", "cat" },
  -- auto_reload = true,
  -- glob        = "*.md",
  -- root        = nil,      -- directory the picker searches; default is the pane's working directory
  -- width       = nil,      -- columns, passed only to renderers with a documented width flag
  -- theme       = nil,      -- style name, passed only to glow (-s) and bat (--theme)
  -- path_search = {},       -- extra directories to look for renderer binaries
}

-- Optional keybindings (Rex docs, Keyboard Shortcuts):
-- rex.bind("alt+m", "md_pick")
-- rex.bind("alt+shift+m", "md_reopen")
