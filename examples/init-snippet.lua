-- What you add to your own ~/.config/rex/init.lua. rex-md never edits that file for you.
--
-- Rex's `require` finds Lua files beside init.lua (Rex docs, Configuration File, "Splitting
-- Configuration"). The module lives elsewhere, so put its lua/ directory on package.path first.
-- Change REX_MD to wherever you cloned the repository.
local REX_MD = os.getenv("HOME") .. "/Code/rex-md"
package.path = REX_MD .. "/lua/?.lua;" .. REX_MD .. "/lua/?/init.lua;" .. package.path

require("rex-md").setup{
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
