-- rex-markdown: read Markdown in a Rex split, using whichever renderer you have.
--
-- rex-markdown is an orchestration layer, not a renderer. It picks the first usable renderer from an
-- ordered chain (rdxt, mddog, bun, mdfried, glow, mdcat, bat, cat), builds its command line, and opens
-- it in a split beside the current pane. See README.md for install and settings, and docs/DESIGN.md
-- for the reasoning.
--
-- The file has two layers. The top half is pure Lua (settings, the adapter table, the command
-- builder, renderer resolution) and never touches the global `rex`, so tests/core_test.lua runs it
-- under a stock Lua 5.1. The bottom half is the thin Rex layer that registers actions. Nothing here
-- calls a Rex API at load time (Rex docs, Configuration File, "Execution Model": load time has no
-- client).
--
-- Rex docs referenced below are the llms-full dump at https://www.superlogical.com/rex/docs/ :
--   Custom Actions            customize/actions.md
--   Custom UI                 customize/custom-ui.md
--   Lua reference             reference/lua.md
--   Lua Scripts               automate/lua-scripts.md
--   Configuration File        customize/config.md

local M = {}

M.version = "0.5.0"

-- Pure core -------------------------------------------------------------------------------------

-- Bun runs `preload` scripts from a bunfig.toml in its working directory and loads .env there, where a
-- LESSOPEN would run a command through less. The pane starts in the document's directory, so without
-- these flags opening a README could run code that sits beside it. The probe needs them too.
-- For the same reason `less` is looked up only in the absolute PATH entries.
local BUN_ISOLATED = { "--config=/dev/null", "--env-file=/dev/null" }
local BUN_RENDER = "const args = process.argv.slice(1); const file = args.pop(); "
  .. "const columns = Number(args[0]) || process.stdout.columns || 80; "
  .. "const out = Bun.markdown.ansi(await Bun.file(file).text(), { columns }); "

-- Every adapter is data. Flags are listed only where the tool's own --help documents them
-- (captures in docs/DESIGN.md, "Renderer facts").
--   binary            program name looked up on disk
--   probe_args        cheap invocation used to prove the binary actually runs
--   reload            "builtin": the renderer watches the file itself
--                     "external": no reload of its own, wrap it in watchexec
--   always_live       builtin reload that cannot be turned off
--   reload_flags      flags that turn builtin reload on
--   flags             always passed, before everything else
--   watch_flags       passed only when a watchexec wrapper is in play
--   idle_flags        passed only when no watchexec wrapper is in play (for example glow's pager)
--   idle_needs_pager  idle_flags start $PAGER, so they are dropped when it cannot start
--   width_flag        flag taking a column count; width_zero says 0 is documented as valid
--   width_arg         the width is a bare argument before the file, not a flag
--   theme_flag        flag taking a theme or style name
--   needs_font_family mdfried blocks on an interactive font prompt without a configured font
M.adapters = {
  rdxt = {
    binary = "rdxt", probe_args = { "--help" }, reload = "builtin", always_live = true,
  },
  mddog = {
    binary = "mdd", probe_args = { "-V" }, reload = "builtin", always_live = true,
  },
  bun = {
    binary = "bun",
    flags = BUN_ISOLATED,
    probe_args = { BUN_ISOLATED[1], BUN_ISOLATED[2], "-e", "if (typeof Bun?.markdown?.ansi !== 'function') process.exit(1)" },
    reload = "external", width_arg = true,
    watch_flags = { "-e", BUN_RENDER .. "process.stdout.write(out);" },
    idle_flags = {
      "-e",
      BUN_RENDER .. 'const less = Bun.which("less", { PATH: (process.env.PATH ?? "").split(":").filter((dir) => dir.startsWith("/")).join(":") }); if (!less) { process.stdout.write(out); } else { const p = Bun.spawn([less, "-R"], { stdin: new Response(out), stdout: "inherit", stderr: "inherit", env: { ...process.env, LESSCHARSET: "utf-8" } }); process.exit(await p.exited); }',
    },
  },
  mdfried = {
    binary = "mdfried", probe_args = { "-V" }, reload = "builtin", reload_flags = { "--watch" },
    needs_font_family = true,
  },
  glow = {
    binary = "glow", probe_args = { "--version" }, reload = "external", idle_flags = { "-p" },
    idle_needs_pager = true,
    width_flag = "-w", width_zero = true, theme_flag = "-s",
  },
  mdcat = {
    binary = "mdcat", probe_args = { "-V" }, reload = "external", width_flag = "--columns",
  },
  bat = {
    binary = "bat", probe_args = { "--version" }, reload = "external",
    flags = { "--paging=never", "-l", "markdown" }, width_flag = "--terminal-width", theme_flag = "--theme",
  },
  cat = {
    -- BSD, macOS and busybox cat have no --version, so prove it runs by reading /dev/null.
    binary = "cat", probe_args = { "/dev/null" }, reload = "external",
  },
}

-- The watcher used for renderers without reload of their own.
M.watcher = { binary = "watchexec", probe_args = { "--version" } }

-- Clipboard readers tried in order under minimal PATH (macOS pbpaste, then Wayland/X11 on Linux).
M.clipboard_tools = {
  { binary = "pbpaste", args = {} },
  { binary = "wl-paste", args = { "--no-newline", "--type", "text" } },
  { binary = "xclip", args = { "-o", "-selection", "clipboard" } },
  { binary = "xsel", args = { "-ob" } },
}

M.PASTE_MAX_FILES = 20

local REASON_BYTES = 90 -- how much of a failing program's message a skip reason quotes

-- Every mode and adapter name, for validation and error messages.
M.all_renderers = { "rdxt", "mddog", "bun", "mdfried", "glow", "mdcat", "bat", "cat" }
M.all_modes = { "tui", "pixel", "auto" }

-- Default chain: renderers that were run against a real Rex server first. rdxt and mddog were never
-- run here, so they are opt-in: list them in `renderers` or force one with renderer=NAME.
M.default_renderers = { "bun", "glow", "mdfried", "mdcat", "bat", "cat" }

local function valid_names()
  return table.concat(M.all_renderers, ", ") .. ", tui, pixel, auto"
end

-- HOME is usable only when absolute. Empty or relative values (for example HOME=".") would turn `~`
-- into a path at the filesystem root or one resolved against whatever directory the program runs in.
local function home()
  local h = os.getenv("HOME") or ""
  if h:sub(1, 1) ~= "/" then return "" end
  return h
end

-- Expand `~` and `~/...` using an absolute HOME. `~user` and an unusable HOME are returned unchanged.
function M.expand_home(path, home_dir)
  if type(home_dir) ~= "string" or home_dir:sub(1, 1) ~= "/" then return path end
  if path == "~" then return home_dir end
  if path:sub(1, 2) == "~/" then return home_dir .. path:sub(2) end
  return path
end

local function copy_list(list)
  local out = {}
  for i, v in ipairs(list) do out[i] = v end
  return out
end

local function append(list, items)
  for _, v in ipairs(items or {}) do list[#list + 1] = v end
end

function M.dirname(path)
  local dir = path:match("^(.*)/[^/]*$")
  if dir == nil then return "." end
  if dir == "" then return "/" end
  return dir
end

function M.basename(path)
  return path:match("([^/]+)$") or path
end

local function require_type(key, value, want)
  if type(value) ~= want then
    error("rex-markdown: setting `" .. key .. "` must be a " .. want .. ", got " .. type(value), 0)
  end
end

-- Merge user settings over the defaults and validate them. Raises a readable error.
function M.configure(user)
  if user == nil then user = {} end
  if type(user) ~= "table" then
    error("rex-markdown: setup expects a table, got " .. type(user), 0)
  end
  local known = {
    renderers = true, width = true, theme = true, auto_reload = true, glob = true,
    root = true, path_search = true, renderer = true, transparent = true, bin = true,
    placement = true, panel_bounds = true,
  }
  for key in pairs(user) do
    if not known[key] then
      error("rex-markdown: unknown setting `" .. tostring(key)
        .. "`. Known: auto_reload, bin, glob, panel_bounds, path_search, placement, renderer, renderers, root, theme, transparent, width", 0)
    end
  end

  local cfg = {
    renderers = copy_list(M.default_renderers),
    renderer = "tui",
    transparent = true,
    bin = nil,
    placement = "auto",
    panel_bounds = { 0.1, 0.06, 0.8, 0.88 },
    width = nil,
    theme = nil,
    auto_reload = true,
    glob = "*.md",
    root = nil,
    path_search = {},
  }

  if user.renderers ~= nil then
    require_type("renderers", user.renderers, "table")
    if #user.renderers == 0 then error("rex-markdown: setting `renderers` must not be empty", 0) end
    for _, name in ipairs(user.renderers) do
      if type(name) ~= "string" or M.adapters[name] == nil then
        error("rex-markdown: unknown renderer `" .. tostring(name) .. "`. Valid: " .. valid_names(), 0)
      end
    end
    cfg.renderers = copy_list(user.renderers)
  end
  if user.width ~= nil then
    require_type("width", user.width, "number")
    if user.width < 0 or user.width % 1 ~= 0 then
      error("rex-markdown: setting `width` must be a whole number of columns, 0 or more", 0)
    end
    cfg.width = user.width
  end
  if user.theme ~= nil then
    require_type("theme", user.theme, "string")
    if user.theme == "" then error("rex-markdown: setting `theme` must not be empty", 0) end
    cfg.theme = user.theme
  end
  if user.auto_reload ~= nil then
    require_type("auto_reload", user.auto_reload, "boolean")
    cfg.auto_reload = user.auto_reload
  end
  if user.glob ~= nil then
    require_type("glob", user.glob, "string")
    if user.glob == "" then error("rex-markdown: setting `glob` must not be empty", 0) end
    cfg.glob = user.glob
  end
  if user.root ~= nil then
    require_type("root", user.root, "string")
    local root = M.expand_home(user.root, home())
    if root:sub(1, 1) ~= "/" then
      error("rex-markdown: setting `root` must be an absolute path or start with `~`, got `" .. user.root .. "`", 0)
    end
    cfg.root = root
  end
  if user.renderer ~= nil then
    require_type("renderer", user.renderer, "string")
    if user.renderer ~= "tui" and user.renderer ~= "pixel" and user.renderer ~= "auto" then
      error("rex-markdown: setting `renderer` must be `tui`, `pixel`, or `auto`, got `" .. user.renderer .. "`", 0)
    end
    cfg.renderer = user.renderer
  end
  if user.transparent ~= nil then
    require_type("transparent", user.transparent, "boolean")
    cfg.transparent = user.transparent
  end
  if user.bin ~= nil then
    require_type("bin", user.bin, "string")
    if user.bin == "" then error("rex-markdown: setting `bin` must not be empty", 0) end
    cfg.bin = M.expand_home(user.bin, home())
  end
  if user.placement ~= nil then
    require_type("placement", user.placement, "string")
    if user.placement ~= "auto" and user.placement ~= "panel" and user.placement ~= "split" then
      error("rex-markdown: setting `placement` must be `auto`, `panel`, or `split`, got `" .. user.placement .. "`", 0)
    end
    cfg.placement = user.placement
  end
  if user.panel_bounds ~= nil then
    require_type("panel_bounds", user.panel_bounds, "table")
    if #user.panel_bounds ~= 4 then
      error("rex-markdown: setting `panel_bounds` must be a 4-number array { x, y, w, h }", 0)
    end
    for i = 1, 4 do
      if type(user.panel_bounds[i]) ~= "number" then
        error("rex-markdown: setting `panel_bounds[" .. i .. "]` must be a number, got " .. type(user.panel_bounds[i]), 0)
      end
    end
    local x, y, w, h = user.panel_bounds[1], user.panel_bounds[2], user.panel_bounds[3], user.panel_bounds[4]
    -- Written as a positive test so NaN, which fails every comparison, is rejected too.
    if not (x >= 0 and y >= 0 and w > 0 and h > 0 and x + w <= 1 and y + h <= 1) then
      error("rex-markdown: setting `panel_bounds` must satisfy x >= 0, y >= 0, w > 0, h > 0, x + w <= 1, y + h <= 1", 0)
    end
    cfg.panel_bounds = copy_list(user.panel_bounds)
  end
  if user.path_search ~= nil then
    require_type("path_search", user.path_search, "table")
    for _, dir in ipairs(user.path_search) do
      if type(dir) ~= "string" then error("rex-markdown: setting `path_search` must be a list of strings", 0) end
    end
    cfg.path_search = {}
    for i, dir in ipairs(user.path_search) do cfg.path_search[i] = M.expand_home(dir, home()) end
  end
  return cfg
end

-- Plans and top-level docs first, then everything else, each group in byte order.
function M.sort_files(files)
  local function rank(path)
    if not path:find("/", 1, true) or path:lower():find("plan", 1, true) then return 0 end
    return 1
  end
  local out = copy_list(files)
  table.sort(out, function(a, b)
    local ra, rb = rank(a), rank(b)
    if ra ~= rb then return ra < rb end
    return a < b
  end)
  return out
end

-- watchexec's own --clear can reach the terminal after a fast renderer has already printed, which
-- blanks the preview. The wrapped command clears the screen itself, then becomes the renderer. The
-- renderer and its arguments are positional parameters, so the shell never parses a file name.
M.CLEAR_THEN_EXEC = [[printf '\033[H\033[2J\033[3J'; exec "$@"]]

-- Wrap a command in `/bin/sh -c 'exec "$@"' sh ...` so Rex's terminal block launcher
-- never invokes a mise shim or multi-call binary with a login-shell `-name` argv[0].
function M.launch_argv(argv)
  if type(argv) ~= "table" or #argv == 0 then return argv end
  if argv[1] == "/bin/sh" then return argv end
  local out = { "/bin/sh", "-c", 'exec "$@"', "sh" }
  for i = 1, #argv do out[#out + 1] = argv[i] end
  return out
end

-- Wrap a renderer command so the pane re-renders when the file changes. watchexec's own help
-- advises watching the containing directory and filtering by file name, because some editors
-- replace the file on save.
-- `link_path` is the symlink that was opened, watched as well because it can be replaced.
local function watch_wrapper(watchexec, watch_path, link_path)
  -- No escape makes watchexec accept a filter ending in a tab or newline.
  local function unfilterable(name)
    return name:match("%s*$"):find("[^ ]") ~= nil
  end
  local base = M.basename(watch_path)
  local argv = { watchexec }
  local function filter(name)
    -- Filters use gitignore syntax: escape its wildcards, a leading # (comment) or ! (negation), and
    -- trailing spaces, which it would otherwise drop.
    local escaped = name:gsub("[\\%*%?%[%]{}]", "\\%0"):gsub("^[#!]", "\\%0")
      :gsub(" +$", function(tail) return (tail:gsub(".", "\\%0")) end)
    -- An attached value avoids option and @argfile parsing of the basename.
    if name:find("^[-@]") then
      argv[#argv + 1] = "--filter=" .. escaped
    else
      append(argv, { "-f", escaped })
    end
  end
  if unfilterable(base) then
    append(argv, { "-w", watch_path })
  else
    append(argv, { "-W", M.dirname(watch_path) })
    filter(base)
  end
  if link_path and not unfilterable(base) and not unfilterable(M.basename(link_path)) then
    append(argv, { "-W", M.dirname(link_path) })
    if M.basename(link_path) ~= base then filter(M.basename(link_path)) end
  end
  -- --shell=none: watchexec otherwise joins the command into one string and runs it through a shell,
  -- so a file name like `a;touch x.md` would execute. With none, each argv element is passed to
  -- execvp as is (`watchexec --help`, "--shell").
  -- -q: watchexec's status lines race the renderer's output the same way.
  append(argv, { "--shell=none", "--ignore-nothing", "-q", "-r", "--", "/bin/sh", "-c", M.CLEAR_THEN_EXEC, "sh" })
  return argv
end

-- Build the result for one adapter that is installed and usable.
local function build(name, adapter, path, cfg, probe, opts, auto_reload)
  local flags = copy_list(adapter.flags or {})
  local reload, via, note = false, nil, nil
  local wrapper = nil

  if adapter.reload == "builtin" then
    if auto_reload then
      append(flags, adapter.reload_flags)
      reload, via = true, "built in"
    elseif adapter.always_live then
      reload, via = true, "built in"
    end
  else
    local watchexec, why
    if auto_reload then
      watchexec, why = probe(M.watcher)
    end
    if watchexec then
      local watch_path, is_link
      if opts.resolve_watch_path then watch_path, is_link = opts.resolve_watch_path(opts.file) end
      wrapper = watch_wrapper(watchexec, watch_path or opts.file, watch_path and is_link and opts.file or nil)
      append(flags, adapter.watch_flags)
      reload, via = true, "watchexec"
    else
      if not adapter.idle_needs_pager or opts.has_pager == nil or opts.has_pager() then
        append(flags, adapter.idle_flags)
      end
      if auto_reload then
        note = "reload is off: " .. name .. " cannot reload by itself and watchexec is unavailable ("
          .. tostring(why or "not found") .. ")"
      end
    end
  end

  -- tostring turns 1e15 into "1e+15", which no renderer parses as a column count.
  local columns = cfg.width ~= nil and string.format("%.0f", cfg.width) or nil
  if cfg.width ~= nil and adapter.width_flag and (cfg.width > 0 or adapter.width_zero) then
    append(flags, { adapter.width_flag, columns })
  end
  if cfg.width ~= nil and cfg.width > 0 and adapter.width_arg then
    append(flags, { columns })
  end
  if cfg.theme ~= nil and adapter.theme_flag then
    append(flags, { adapter.theme_flag, cfg.theme })
  end

  local argv = wrapper or {}
  argv[#argv + 1] = path
  append(argv, flags)
  argv[#argv + 1] = opts.file

  return { ok = true, adapter = name, path = path, argv = argv, reload = reload, reload_via = via, reload_note = note }
end

-- Resolve the PixelGUI renderer binary (`rex-markdown-pixel` or `cfg.bin`).
function M.resolve_pixel(cfg, probe, opts)
  local auto_reload = cfg.auto_reload
  if opts.auto_reload ~= nil then auto_reload = opts.auto_reload end

  local bin = (cfg and cfg.bin) or "rex-markdown-pixel"
  -- The binary installs without its GUI runtime. --require-runtime makes the probe fail then, so
  -- `auto` can fall back; builds that predate the flag ignore it.
  local path, reason = probe({ binary = bin, probe_args = { "--version", "--require-runtime" } })
  if not path then
    return {
      ok = false,
      skipped = { { name = "pixel", reason = reason or ("`" .. bin .. "` not found") } },
    }
  end

  local argv = { path, "open", opts.file }
  if cfg.transparent then
    argv[#argv + 1] = "--transparent"
  end
  if not auto_reload then
    argv[#argv + 1] = "--no-watch"
  end
  local theme = (opts and opts.theme) or (cfg and cfg.theme)
  if theme ~= nil then
    argv[#argv + 1] = "--theme"
    argv[#argv + 1] = theme
  end

  return {
    ok = true,
    adapter = "pixel",
    path = path,
    argv = argv,
    reload = auto_reload,
    reload_via = auto_reload and "sse" or nil,
    skipped = {},
  }
end

-- Resolve whether to open in a floating panel ("panel") or a split ("split").
function M.resolve_placement(cfg, adapter, override)
  if override ~= nil then
    if type(override) ~= "string" or (override ~= "auto" and override ~= "panel" and override ~= "split") then
      error("rex-markdown: `placement` must be `auto`, `panel`, or `split`, got `" .. tostring(override) .. "`", 0)
    end
  end
  local effective = override ~= nil and override or (cfg and cfg.placement) or "auto"
  if effective == "panel" or (effective == "auto" and adapter == "pixel") then
    return "panel"
  end
  return "split"
end

-- Raise for a per-action renderer or placement that can never work, before anything is asked or written.
function M.check_overrides(cfg, only, placement)
  if only ~= nil and only ~= "pixel" and only ~= "auto" and only ~= "tui" and M.adapters[only] == nil then
    error("rex-markdown: unknown renderer `" .. tostring(only) .. "`. Valid: " .. valid_names(), 0)
  end
  M.resolve_placement(cfg, nil, placement)
end

-- ripgrep argument lists whose common results are the files matching `glob`. `-g` is an override: a file
-- it matches is listed even when .gitignore or the hidden-file rule excludes it. A file type obeys
-- .gitignore, but matches base names only (so a glob with a directory part needs both listings) and
-- still lists hidden files. The second result says whether the caller must drop those.
function M.list_args(glob)
  if glob:sub(1, 1) == "!" then return { { "-g", glob } }, false end
  local name = glob:match("[^/]+$") or "*"
  local _, opening = name:gsub("{", "")
  local _, closing = name:gsub("}", "")
  if opening ~= closing then name = "*" end -- the last slash was inside a {a/b,c} group
  local drop_hidden = name:sub(1, 1) ~= "."
  local colon = name:find(":", 1, true) ~= nil
  if colon then name = "*" end -- ripgrep splits a type definition at every colon and has no escape
  local lists = { { "--type-add", "rxm:" .. name, "-t", "rxm" } }
  if colon or glob:find("/", 1, true) then lists[2] = { "-g", glob } end
  return lists, drop_hidden
end

-- Build picker items for `files` under `dir`, stopping before either of Rex's limits on a prompt.
function M.pick_items(dir, files, max_items, max_bytes)
  local function json_size(text)
    local _, quoted = text:gsub('[\\"]', "")
    local _, control = text:gsub("%c", "")
    return #text + quoted + 5 * control
  end
  local items, bytes = {}, 0
  for i = 1, math.min(#files, max_items) do
    local rel = files[i]
    local parent = M.dirname(rel)
    local item = { id = dir .. "/" .. rel, title = M.basename(rel), subtitle = parent ~= "." and parent or nil,
                   icon = "document" }
    -- 80 covers the keys and punctuation of one item.
    bytes = bytes + json_size(item.id) + json_size(item.title) + json_size(item.subtitle or "") + 80
    if bytes > max_bytes then break end
    items[i] = item
  end
  return items
end

-- Choose a renderer.
--   cfg    result of M.configure
--   probe  function(adapter) -> absolute path, or nil plus a reason; injected so tests need no disk
--   opts   file (absolute path), has_font_family (bool), only (renderer name or mode to force),
--          auto_reload (optional bool override), resolve_watch_path (optional function(file)
--          returning the absolute watch path or nil, then whether file is itself a symlink),
--          has_pager (optional function() -> bool; a pager is assumed without it)
-- Returns { ok = true, adapter, path, argv, reload, reload_via, reload_note, skipped } or
-- { ok = false, skipped }. skipped is a list of { name, reason } in chain order.
function M.resolve(cfg, probe, opts)
  local mode = cfg.renderer or "tui"
  local chain = cfg.renderers
  local force_adapter = false

  if opts.only ~= nil then
    if opts.only == "pixel" or opts.only == "auto" or opts.only == "tui" then
      mode = opts.only
    elseif M.adapters[opts.only] ~= nil then
      mode = "tui"
      chain = { opts.only }
      force_adapter = true
    else
      error("rex-markdown: unknown renderer `" .. tostring(opts.only) .. "`. Valid: " .. valid_names(), 0)
    end
  end

  local skipped = {}
  if not force_adapter and (mode == "pixel" or mode == "auto") then
    local px = M.resolve_pixel(cfg, probe, opts)
    if px.ok or mode == "pixel" then
      return px
    end
    append(skipped, px.skipped)
  end

  local auto_reload = cfg.auto_reload
  if opts.auto_reload ~= nil then auto_reload = opts.auto_reload end

  for _, name in ipairs(chain) do
    local adapter = M.adapters[name]
    local path, reason
    if adapter.needs_font_family and not opts.has_font_family then
      reason = "mdfried asks for a header font on first run and would block the pane; set `font_family` in "
        .. "~/.config/mdfried/config.toml (name must match `fc-list`)"
    else
      path, reason = probe(adapter)
    end
    if path then
      local result = build(name, adapter, path, cfg, probe, opts, auto_reload)
      result.skipped = skipped
      return result
    end
    skipped[#skipped + 1] = { name = name, reason = reason or "unavailable" }
  end
  return { ok = false, skipped = skipped }
end

local function describe_skipped(skipped)
  local parts = {}
  for i, s in ipairs(skipped) do parts[i] = s.name .. " (" .. s.reason .. ")" end
  return table.concat(parts, "; ")
end

function M.format_notice(result, file)
  local msg = "rex-markdown: opened " .. M.basename(file) .. " with " .. result.adapter
  if result.reload then
    msg = msg .. ", reload on (" .. result.reload_via .. ")"
  elseif result.reload_note then
    msg = msg .. ". " .. result.reload_note
  else
    msg = msg .. ", reload off"
  end
  if #result.skipped > 0 then
    msg = msg .. ". Skipped: " .. describe_skipped(result.skipped)
  end
  return msg
end

function M.format_failure(result, file)
  return "rex-markdown: no usable renderer for " .. M.basename(file) .. ". Tried: " .. describe_skipped(result.skipped)
end

-- Rex rejects a whole pick when one id is not valid UTF-8, and its Lua has no `utf8` library.
function M.is_utf8(text)
  local i = 1
  while i <= #text do
    local lead = text:byte(i)
    local extra, low, high = 0, 128, 191
    if lead >= 194 and lead <= 223 then extra = 1
    elseif lead >= 224 and lead <= 239 then
      extra = 2
      if lead == 224 then low = 160 elseif lead == 237 then high = 159 end
    elseif lead >= 240 and lead <= 244 then
      extra = 3
      if lead == 240 then low = 144 elseif lead == 244 then high = 143 end
    elseif lead >= 128 then return false end
    for offset = 1, extra do
      local byte = text:byte(i + offset)
      if byte == nil or byte < low or byte > high then return false end
      low, high = 128, 191
    end
    i = i + extra + 1
  end
  return true
end

-- The first non-empty line of a program's output, for use in a message: no terminal escapes or control
-- characters, and at most `limit` bytes, cut between UTF-8 characters. nil when there is none.
function M.first_line(text, limit)
  local plain = (text or ""):gsub("\27%[[0-?]*[ -/]*[@-~]", "")
    :gsub("\27%][^\7\27]*\7", ""):gsub("\27%][^\7\27]*\27\\", "")
  local line = plain:match("[^\r\n]+")
  if line == nil then return nil end
  line = line:gsub("%c", " ")
  if #line <= limit then return line end
  local cut = limit
  while cut > 0 and (line:byte(cut + 1) or 0) >= 128 and line:byte(cut + 1) < 192 do cut = cut - 1 end
  return line:sub(1, cut) .. "..."
end

-- Rex Lua reference, rex.action: `ctx.server` is set when the action runs against another server.
function M.is_remote(ctx)
  return type(ctx) == "table" and ctx.server ~= nil
end

-- Read the state file's text back into a path. Only an absolute path is trusted: a relative one would
-- resolve against whatever directory the server happens to run in and could open an unrelated file.
function M.parse_last(text)
  if type(text) ~= "string" then return nil end
  -- The whole text, not its first line: a file name may contain a newline.
  local path = text:gsub("\n$", "")
  if path:sub(1, 1) ~= "/" or path:find("\0", 1, true) then return nil end
  return path
end

function M.is_blank(text)
  return type(text) ~= "string" or text:match("^%s*$") ~= nil
end

-- nil when HOME is missing or relative: joining it would name a directory at / or beside the program.
function M.paste_dir(home_dir)
  local h = home_dir ~= nil and home_dir or home()
  if type(h) ~= "string" or h:sub(1, 1) ~= "/" then return nil end
  return h .. "/.cache/rex-markdown/pastes"
end

function M.paste_filename(timestamp, suffix)
  local ts = os.date("!%Y%m%d-%H%M%S", timestamp or os.time())
  if suffix ~= nil then
    return string.format("paste-%s-%02d.md", ts, suffix)
  end
  return "paste-" .. ts .. ".md"
end

-- Return the oldest generated paste names to delete so at most `max_files` remain. Files the user
-- named are neither counted nor deleted, and `keep` survives even if the clock moved backwards.
function M.files_to_prune(names, max_files, keep)
  local limit = max_files or M.PASTE_MAX_FILES
  local matched = {}
  for _, name in ipairs(names or {}) do
    if type(name) == "string"
      and (name:match("^paste%-%d+%-%d+%.md$") or name:match("^paste%-%d+%-%d+%-%d+%.md$")) then
      matched[#matched + 1] = name
    end
  end
  if #matched <= limit then return {} end
  local function sort_key(name)
    local stem, suf = name:match("^(paste%-%d+%-%d+)%-(%d+)%.md$")
    if stem then return stem, tonumber(suf) end
    local base = name:match("^(paste%-%d+%-%d+)%.md$")
    if base then return base, 0 end
    return name, 0
  end
  table.sort(matched, function(a, b)
    local sa, na = sort_key(a)
    local sb, nb = sort_key(b)
    if sa ~= sb then return sa < sb end
    if na ~= nb then return na < nb end
    return a < b
  end)
  local drop = {}
  for _, name in ipairs(matched) do
    if #drop == #matched - limit then break end
    if name ~= keep then drop[#drop + 1] = name end
  end
  return drop
end

-- Wrap pbpaste with `/usr/bin/env LC_CTYPE=UTF-8` so macOS launchd's minimal environment
-- (missing LANG/LC_CTYPE) does not coerce UTF-8 clipboard text into MacRoman or `?`.
function M.clipboard_exec_argv(argv, has_env)
  if argv[1] and M.basename(argv[1]) == "pbpaste" and has_env then
    local wrapped = { "/usr/bin/env", "LC_CTYPE=UTF-8" }
    append(wrapped, argv)
    return wrapped
  end
  return argv
end

-- Try each clipboard reader in order.
--   find_bin(binary) -> absolute path or nil
--   exec_fn(argv)    -> { ok = bool, stdout = string, stderr = string, code = number } or nil
-- Returns (text, tool_binary) on success, or (nil, reason) if no tool worked.
function M.read_clipboard(find_bin, exec_fn)
  local reasons = {}
  for _, tool in ipairs(M.clipboard_tools) do
    local bin = find_bin(tool.binary)
    if bin then
      local argv = { bin }
      append(argv, tool.args)
      local r, err = exec_fn(argv)
      if r ~= nil and r.ok then
        return r.stdout or "", tool.binary
      end
      local detail = err
      if r ~= nil then
        detail = M.first_line((r.stderr ~= "" and r.stderr) or r.stdout, REASON_BYTES) or ("exit " .. tostring(r.code))
      end
      reasons[#reasons + 1] = tool.binary .. " (" .. tostring(detail or "failed") .. ")"
    end
  end
  if #reasons == 0 then
    return nil, "no clipboard tool found (tried pbpaste, wl-paste, xclip, xsel)"
  end
  return nil, table.concat(reasons, "; ")
end

-- Rex layer -------------------------------------------------------------------------------------
-- Everything below needs the global `rex` and runs only inside an action's `run`.

local TERMINAL = "com.superlogical.terminal"
local SHELL = "com.superlogical.terminal.shell"
local PICK_LIMIT = 2000 -- Custom UI, "Asking for a Choice": a pick takes at most 2,000 items
local PICK_BYTES = 500000 -- and Rex refuses a prompt over 524,288 bytes of JSON

local config = M.configure()
local last_file = nil
local last_unsaved = false -- the state file could not be written, so it names an older file
local setup_prefix = nil

local function state_dir()
  local h = home()
  if h == "" then return nil end
  return h .. "/.cache/rex-markdown"
end

local MAX_FILE_KB = 5120 -- warn above 5 MB; glow and the watcher re-render the whole file

-- Never io.open a path to validate it: opening a FIFO blocks until a writer appears.
-- Lua reference, rex.exec: runs without a shell, bounded by `timeout`; non-zero exit is a result.
local function test_path(flag, path)
  local r = rex.exec({ "test", flag, path }, { timeout = 5 })
  return r ~= nil and r.ok == true
end

-- Returns nil when `file` is a readable regular file, else a reason.
local function check_file(file)
  if not test_path("-e", file) then return "does not exist" end
  if not test_path("-f", file) then return "is not a regular file (directory, pipe, socket or device)" end
  if not test_path("-r", file) then return "is not readable" end
  return nil
end

local function resolve_watch_path(file)
  local r = rex.exec({ "realpath", file }, { timeout = 2 })
  if r and r.ok then
    local path = r.stdout:gsub("\n$", "")
    if path:sub(1, 1) == "/" and not path:find("\0", 1, true) then return path, test_path("-L", file) end
  end
end

-- glow runs $PAGER, or less, and prints only an error when that is missing.
local function has_pager()
  local r = rex.exec({ "/bin/sh", "-c", 'set -f; set -- ${PAGER:-less}; command -v "$1"' }, { timeout = 5 })
  return r ~= nil and r.ok == true
end

local function file_is_large(file)
  -- find -size +Nk is POSIX; rounds up to whole kilobytes.
  local r = rex.exec({ "find", "-H", file, "-maxdepth", "0", "-size", "+" .. MAX_FILE_KB .. "k", "-print" }, { timeout = 5 })
  return r ~= nil and r.ok == true and r.stdout ~= ""
end

function M.search_dirs(cfg, env_path, home_dir, env_opts)
  local dirs, seen = {}, {}
  local h = home_dir ~= nil and home_dir or home()
  local opts = env_opts or {}
  local amber_prefix = opts.amber_prefix ~= nil and opts.amber_prefix or os.getenv("AMBER_PREFIX")
  local xdg_data_home = opts.xdg_data_home ~= nil and opts.xdg_data_home or os.getenv("XDG_DATA_HOME")
  local prefix = opts.prefix ~= nil and opts.prefix or setup_prefix
  -- Programs run in the document's directory, so a relative entry (PATH=.:...) could run a file beside it.
  local function add(dir)
    if dir ~= nil and dir:sub(1, 1) == "/" and not seen[dir] then
      seen[dir] = true
      dirs[#dirs + 1] = dir
    end
  end
  for _, d in ipairs((cfg and cfg.path_search) or {}) do add(d) end
  if amber_prefix and amber_prefix ~= "" then add(amber_prefix .. "/bin") end
  if xdg_data_home and xdg_data_home ~= "" then add(xdg_data_home .. "/rex/plugins/.amber/bin") end
  if h ~= "" then add(h .. "/.local/share/rex/plugins/.amber/bin") end
  if prefix and prefix ~= "" then add(prefix .. "/bin") end
  -- mise, Homebrew (Apple Silicon) and user-local installs are not on a launchd server's minimal PATH.
  -- Without HOME these would name directories at the filesystem root.
  if h ~= "" then
    add(h .. "/.local/share/mise/shims")
    add(h .. "/.local/bin")
    add(h .. "/.cargo/bin")
    add(h .. "/.bun/bin")
  end
  for d in (env_path ~= nil and env_path or (os.getenv("PATH") or "")):gmatch("[^:]+") do add(d) end
  add("/opt/homebrew/bin")
  add("/usr/local/bin")
  add("/usr/bin")
  add("/bin")
  return dirs
end

-- A probe that finds a binary on disk and proves it runs. A mise shim can exist for a tool that has
-- no active version; running it fails, so every candidate is tried in order and the first one that
-- runs wins. The first failure is reported only when nothing works. `cwd` is where the program will
-- run: a shim can work in one directory and refuse in another (an untrusted mise.toml, for example).
local function make_probe(cfg, cwd)
  local dirs = M.search_dirs(cfg)
  local cache = {}
  return function(adapter)
    local hit = cache[adapter.binary]
    if hit == nil then
      hit = {}
      local candidates = {}
      if adapter.binary:sub(1, 1) == "/" then
        candidates[1] = adapter.binary
      else
        for i, dir in ipairs(dirs) do
          candidates[i] = dir .. "/" .. adapter.binary
        end
      end
      for _, candidate in ipairs(candidates) do
        -- Regular file with the executable bit (`test -f` follows symlinks, so shims count).
        local r0 = rex.exec({ "test", "-f", candidate, "-a", "-x", candidate }, { timeout = 5 })
        if r0 ~= nil and r0.ok then
          local argv = { candidate }
          append(argv, adapter.probe_args)
          -- Lua reference, rex.exec: runs without a shell; non-zero exit is a result, check `ok`.
          local r, err = rex.exec(argv, { cwd = cwd, timeout = 5 })
          local reason
          if r == nil then
            reason = "`" .. candidate .. "` did not start: " .. tostring(err)
          elseif not r.ok then
            local first = M.first_line((r.stderr ~= "" and r.stderr) or r.stdout, REASON_BYTES)
              or "exit " .. tostring(r.code)
            reason = "`" .. candidate .. "` is present but does not run (" .. first .. ")"
          else
            hit.path, hit.reason = candidate, nil
            break
          end
          hit.reason = hit.reason or reason
        end
      end
      if not hit.path and not hit.reason then
        hit.reason = "`" .. adapter.binary .. "` not found"
      end
      cache[adapter.binary] = hit
    end
    return hit.path, hit.reason
  end
end

local function mdfried_has_font_family()
  local base = os.getenv("XDG_CONFIG_HOME") or ""
  -- As mdfried does: an empty or relative value counts as unset.
  if base:sub(1, 1) ~= "/" then
    local h = home()
    if h == "" then return false end
    base = h .. "/.config"
  end
  local f = io.open(base .. "/mdfried/config.toml", "r")
  if not f then return false end
  local text = f:read("*a") or "" -- nil when it is a directory
  f:close()
  for line in text:gmatch("[^\r\n]+") do
    if line:match("^%s*font_family%s*=") then return true end
  end
  return false
end

local function read_last()
  -- The state file wins over memory: `rex do init.lua --action` runs in another Lua state.
  if last_unsaved then return last_file end
  local dir = state_dir()
  if not dir then return last_file end
  local f = io.open(dir .. "/last", "r")
  if not f then return last_file end
  local path = M.parse_last(f:read("*a"))
  f:close()
  if path then last_file = path end
  return last_file
end

local function remember(file)
  last_file, last_unsaved = file, true
  local dir = state_dir()
  if not dir then
    -- Lua reference, rex.log
    rex.log("warn", "rex-markdown: could not record the last file: HOME is not set to an absolute path")
    return
  end
  -- Lua reference, rex.exec: used to create the cache directory, since io.open cannot.
  local r = rex.exec({ "mkdir", "-p", dir }, { timeout = 5 })
  -- Write a sibling and rename it over the state file: a reader in another Lua state (`rex do`) never
  -- sees a truncated file, and two writers never interleave.
  local final = dir .. "/last"
  local tmp = string.format("%s.%d.%s", final, os.time(), tostring({}):match("0x(%x+)") or "x")
  local f = r and r.ok and io.open(tmp, "w")
  local saved = false
  if f then
    local wrote = f:write(file, "\n")
    local closed = f:close()
    saved = wrote and closed and os.rename(tmp, final)
    if not saved then os.remove(tmp) end
  end
  if not saved then
    -- Lua reference, rex.log
    rex.log("warn", "rex-markdown: could not record the last file under " .. dir)
    return
  end
  last_unsaved = false
end

-- Directory relative paths resolve against: the `root` setting, then the working directory of the
-- program in the invoking pane (best effort, as the rdxt plugin does).
local function pane_dir(ctx)
  if config.root then return config.root end
  if ctx.block_id ~= nil then
    -- Lua reference, rex.block.call, terminal method `process`
    local ok, info = pcall(rex.block.call, TERMINAL, "process", { session_id = ctx.session_id, block_id = ctx.block_id })
    if ok and type(info) == "table" and type(info.foreground) == "table"
      and type(info.foreground.cwd) == "string" and info.foreground.cwd ~= "" then
      return info.foreground.cwd
    end
  end
  return nil
end

-- Directory the picker searches: as above, then the directory of the last opened file. The picker
-- shows what it found; an explicit relative path must not silently open another project's file.
-- There is no HOME fallback; nil means "ask for `root`".
local function base_dir(ctx)
  local dir = pane_dir(ctx)
  if dir then return dir end
  local last = read_last()
  if last then return M.dirname(last) end
  return nil -- no safe default: scanning $HOME is slow and surprising
end

local NO_ROOT = "rex-markdown: cannot tell which directory to use. Set `root` in setup{}, or run from a pane "
  .. "whose program has a working directory."

local function absolute(path, ctx)
  path = M.expand_home(path, home())
  if path:sub(1, 1) == "/" then return path end
  local base = pane_dir(ctx)
  if not base then error(NO_ROOT, 0) end
  if not test_path("-d", base) then error("rex-markdown: directory does not exist: " .. base, 0) end
  return base .. "/" .. path
end

local function refuse_remote(ctx)
  if M.is_remote(ctx) then
    error("rex-markdown: documents on a remote Rex host are not supported yet; rex.exec and the renderers run "
      .. "on the server machine. Run rex-markdown in a session on the machine that holds the file.", 0)
  end
end

local function list_markdown(ctx)
  local dir = base_dir(ctx)
  if not dir then error(NO_ROOT, 0) end
  if not test_path("-d", dir) then error("rex-markdown: directory does not exist: " .. dir, 0) end
  local probe = make_probe(config, dir)
  local rg, why = probe({ binary = "rg", probe_args = { "--version" } })
  if not rg then error("rex-markdown: cannot list files without ripgrep: " .. tostring(why), 0) end
  local function list(args)
    -- --follow lists symlinked files; -0 separates names with NUL so newlines in names survive. rg
    -- still honours .gitignore, .ignore and hidden-file rules (see README). --no-config: a
    -- RIPGREP_CONFIG_PATH file with --hidden or --glob would change which files are listed.
    local argv = { rg, "--no-config", "--files", "--follow", "-0" }
    append(argv, args)
    -- Lua reference, rex.exec with `cwd`
    local r = rex.exec(argv, { cwd = dir, timeout = 10 })
    if r == nil or r.code == -1 or r.timed_out then
      error("rex-markdown: listing files under " .. dir .. " failed or timed out (10s)", 0)
    end
    -- rg exits 1 when nothing matched and 2 on errors. One dangling symlink or unreadable directory is
    -- an error too, and the rest of the list is still good.
    if r.code ~= 0 and r.code ~= 1 then
      local first = M.first_line(r.stderr, 300) or "exit " .. tostring(r.code)
      if (r.stdout or "") == "" then error("rex-markdown: rg failed under " .. dir .. ": " .. first, 0) end
      rex.log("warn", "rex-markdown: some files under " .. dir .. " could not be listed: " .. first)
    end
    return r.stdout
  end
  local lists, drop_hidden = M.list_args(config.glob)
  local allowed
  if lists[2] then
    allowed = {}
    for name in list(lists[2]):gmatch("[^%z]+") do allowed[name] = true end
  end
  local files, unusable = {}, 0
  for name in list(lists[1]):gmatch("[^%z]+") do
    local hidden = drop_hidden and M.basename(name):sub(1, 1) == "."
    if not hidden and (allowed == nil or allowed[name]) then
      if M.is_utf8(name) then files[#files + 1] = name else unusable = unusable + 1 end
    end
  end
  if unusable > 0 then
    rex.log("warn", "rex-markdown: skipped " .. unusable .. " file name(s) that are not valid UTF-8")
  end
  if #files == 0 then
    error("rex-markdown: no files matching `" .. config.glob .. "` under " .. dir, 0)
  end
  return dir, M.sort_files(files)
end

local function pick_file(ctx)
  local dir, files = list_markdown(ctx)
  local items = M.pick_items(dir, files, PICK_LIMIT, PICK_BYTES)
  local title = "Open Markdown"
  if #files > #items then
    title = "Open Markdown (first " .. #items .. " of " .. #files .. "; narrow `glob` or `root`)"
    rex.log("warn", "rex-markdown: picker shows the first " .. #items .. " of " .. #files .. " files") -- Lua reference, rex.log
  end
  -- Custom UI, rex.ui.pick: only inside an action's `run`; returns the chosen id, or nil and a reason.
  local id, why = rex.ui.pick{ title = title, placeholder = "Filter files", items = items }
  if id == nil and why ~= nil and why ~= "cancelled" then
    error("rex-markdown: the picker is unavailable (" .. tostring(why) .. "). Use md_open path=FILE instead.", 0)
  end
  return id
end

local function find_executable(binary, cfg)
  for _, dir in ipairs(M.search_dirs(cfg)) do
    local candidate = dir .. "/" .. binary
    local r0 = rex.exec({ "test", "-f", candidate, "-a", "-x", candidate }, { timeout = 5 })
    if r0 ~= nil and r0.ok then
      return candidate
    end
  end
  return nil
end

local function read_system_clipboard(cfg)
  return M.read_clipboard(
    function(binary) return find_executable(binary, cfg) end,
    function(argv)
      return rex.exec(M.clipboard_exec_argv(argv, test_path("-x", "/usr/bin/env")), { timeout = 3 })
    end
  )
end

local function prune_pastes(dir, keep)
  local r = rex.exec({ "ls", "-1", dir }, { timeout = 5 })
  if r == nil or not r.ok then return end
  local names = {}
  for line in (r.stdout or ""):gmatch("[^\r\n]+") do
    names[#names + 1] = line
  end
  for _, old in ipairs(M.files_to_prune(names, M.PASTE_MAX_FILES, keep)) do
    os.remove(dir .. "/" .. old)
  end
end

-- Names handed out by this Lua state. test_path yields, so two pastes in the same second could
-- otherwise both find the same name free and overwrite each other.
local claimed_pastes = {}

local function write_paste(text)
  local dir = M.paste_dir(home())
  if not dir then
    error("rex-markdown: cannot store a paste without HOME set to an absolute path", 0)
  end
  local r = rex.exec({ "mkdir", "-p", dir }, { timeout = 5 })
  if r == nil or not r.ok then
    error("rex-markdown: could not create paste directory " .. dir, 0)
  end
  local now = os.time()
  local file, suffix = dir .. "/" .. M.paste_filename(now), 0
  while true do
    if not claimed_pastes[file] then
      claimed_pastes[file] = true -- before exec yields
      -- noclobber makes the create atomic across Lua states: `rex do` runs each action in its own, so
      -- two pastes in the same second must not both find the name free and overwrite each other.
      -- umask 077 keeps the paste file private (0600) from creation.
      local made = rex.exec({ "/bin/sh", "-c", 'umask 077; set -C; : > "$1"', "sh", file }, { timeout = 5 })
      if made ~= nil and made.ok then break end
      if not test_path("-e", file) then
        error("rex-markdown: could not create paste file " .. file, 0)
      end
    end
    suffix = suffix + 1
    if suffix > 999 then error("rex-markdown: too many pastes in one second under " .. dir, 0) end
    file = dir .. "/" .. M.paste_filename(now, suffix)
  end
  local f, err = io.open(file, "w")
  if not f then
    os.remove(file)
    error("rex-markdown: could not write paste file " .. file .. ": " .. tostring(err), 0)
  end
  -- A full disk may only show up when the buffer is flushed by close.
  local written, write_err = f:write(text, text:sub(-1) ~= "\n" and "\n" or "")
  local closed, close_err = f:close()
  if not written or not closed then
    os.remove(file)
    error("rex-markdown: could not write paste file " .. file .. ": " .. tostring(write_err or close_err), 0)
  end
  return file
end

-- new_layer defaults to the active window, which need not be the invoking pane's.
local function window_of(block_id)
  if block_id == nil then return nil end
  local info = rex.session.describe_block{ block_id = block_id }
  return info and info.block and info.block.window_id
end

local function open_file(ctx, file, only, opts)
  -- Any extension is allowed (a plan may be .txt or .markdown); only regular files are.
  local bad = check_file(file)
  if bad then error("rex-markdown: cannot read " .. file .. ": " .. bad, 0) end
  local result = M.resolve(config, make_probe(config, M.dirname(file)), {
    file = file,
    has_font_family = mdfried_has_font_family(),
    only = only,
    auto_reload = opts and opts.auto_reload,
    theme = opts and opts.theme,
    resolve_watch_path = resolve_watch_path,
    has_pager = has_pager,
  })
  if not result.ok then error(M.format_failure(result, file), 0) end

  local command = M.launch_argv(result.argv)
  local placement = M.resolve_placement(config, result.adapter, opts and opts.placement)
  local opened, err
  if placement == "panel" then
    opened, err = rex.session.new_layer{
      session_id = ctx.session_id, window_id = window_of(ctx.block_id),
      bounds = config.panel_bounds,
      focus = true,
      layout = rex.layout.block{
        flavor = SHELL, label = "md",
        options = { shell = "none", login = false, cwd = M.dirname(file), command = command, exit = { on_completion = false } },
      },
    }
    if err ~= nil then error("rex-markdown: could not open a panel: " .. tostring(err), 0) end
  else
    -- A zoomed pane hides every new split behind it. By window, not block: zoom_block{ block_id } also
    -- moves the focus. Without a zoom this is a no-op.
    local window_id = window_of(ctx.block_id)
    if window_id ~= nil then
      rex.session.zoom_block{ session_id = ctx.session_id, window_id = window_id, zoom = false }
    end
    -- Lua reference, rex.session.new_split and rex.layout.block; Lua Scripts, "Example: Run Tests in a
    -- Split". `shell = "none"` starts `command` directly, so every path is absolute. `exit.on_completion
    -- = false` keeps the output after a one-shot renderer exits. `focus = false` leaves the invoking
    -- pane focused. A nil anchor_id splits the focused block.
    opened, err = rex.session.new_split{
      anchor_id = ctx.block_id, direction = "horizontal", side = "after", ratio = 0.5, focus = false,
      layout = rex.layout.block{
        flavor = SHELL, label = "md",
        options = { shell = "none", login = false, cwd = M.dirname(file), command = command, exit = { on_completion = false } },
      },
    }
    if err ~= nil then error("rex-markdown: could not open a split: " .. tostring(err), 0) end
  end

  remember(file)
  local notice = M.format_notice(result, file)
  if file_is_large(file) then
    notice = notice .. ". Warning: file is over " .. MAX_FILE_KB .. " KB, rendering may be slow"
  end
  rex.log("info", notice) -- Lua reference, rex.log
  local out = {
    block_id = opened and opened.block_ids and opened.block_ids[1], path = file, renderer = result.adapter,
    reload = result.reload, notice = notice,
  }
  if #result.skipped > 0 then out.skipped = describe_skipped(result.skipped) end
  return out
end

local registered = false

local function register()
  if registered then return end
  -- Custom Actions, "Defining an Action" and "Arguments". Action names allow lowercase letters,
  -- digits and underscores; `args` makes `rex do md_open path=...` validate its arguments.
  rex.action{
    name = "md_open", title = "Markdown: Open File…", category = "Markdown",
    description = "Open a Markdown file in a split beside this pane. With path=FILE it opens that file; without one it shows a picker.",
    keywords = "markdown md read view preview plan docs",
    args = { path = "string?", renderer = "string?", placement = "string?" },
    run = function(ctx, args)
      refuse_remote(ctx)
      M.check_overrides(config, args.renderer, args.placement)
      local file
      if args.path ~= nil then
        file = absolute(args.path, ctx)
      else
        file = pick_file(ctx)
        if file == nil then return end
      end
      return open_file(ctx, file, args.renderer, { placement = args.placement })
    end,
  }

  rex.action{
    name = "md_pick", title = "Markdown: Pick File…", category = "Markdown",
    description = "Choose one of this repository's Markdown files and open it in a split.",
    keywords = "markdown md read view preview plan docs picker",
    args = { renderer = "string?", placement = "string?" },
    run = function(ctx, args)
      refuse_remote(ctx)
      M.check_overrides(config, args.renderer, args.placement)
      local file = pick_file(ctx)
      if file == nil then return end
      return open_file(ctx, file, args.renderer, { placement = args.placement })
    end,
  }

  rex.action{
    name = "md_reopen", title = "Markdown: Reopen Last File", category = "Markdown",
    description = "Open the most recently opened Markdown file again.",
    keywords = "markdown md again last recent",
    args = { renderer = "string?", placement = "string?" },
    run = function(ctx, args)
      refuse_remote(ctx)
      M.check_overrides(config, args.renderer, args.placement)
      local file = read_last()
      if not file then error("rex-markdown: no previous file. Run md_open or md_pick first.", 0) end
      return open_file(ctx, file, args.renderer, { placement = args.placement })
    end,
  }

  rex.action{
    name = "md_paste", title = "Markdown: Render Clipboard / Pasted Markdown", category = "Markdown",
    description = "Render Markdown from text=, the system clipboard, or an input prompt in a split.",
    keywords = "markdown md paste clipboard render preview snippet",
    args = { text = "string?", renderer = "string?", prompt = "boolean?", placement = "string?" },
    run = function(ctx, args)
      refuse_remote(ctx)
      M.check_overrides(config, args.renderer, args.placement)
      local text, source
      if args.text ~= nil then
        text, source = args.text, "arg"
      elseif args.prompt == true then
        -- Custom UI, rex.ui.input: only inside an action's `run` (never wrapped in pcall).
        local val, why = rex.ui.input{
          title = "Render Markdown",
          placeholder = "Paste or type Markdown…",
          confirm = "Render",
        }
        if val == nil then
          if why ~= nil and why ~= "cancelled" then
            error("rex-markdown: paste prompt unavailable (" .. tostring(why) .. "). Use md_paste text=... instead.", 0)
          end
          local msg = "rex-markdown: paste cancelled"
          rex.log("info", msg)
          return { cancelled = true, notice = msg }
        end
        text, source = val, "prompt"
      else
        local clip, clip_info = read_system_clipboard(config)
        if clip ~= nil and not M.is_blank(clip) then
          text, source = clip, "clipboard:" .. tostring(clip_info)
        else
          -- Clipboard empty or unreadable; fall back cleanly to rex.ui.input.
          local val, why = rex.ui.input{
            title = "Render Markdown (clipboard empty)",
            placeholder = "Paste or type Markdown…",
            confirm = "Render",
          }
          if val == nil then
            if why == "cancelled" then
              local msg = "rex-markdown: clipboard is empty and prompt was cancelled"
              rex.log("info", msg)
              return { cancelled = true, notice = msg }
            end
            local msg = "rex-markdown: clipboard is empty"
            if clip == nil and clip_info then
              msg = "rex-markdown: could not read clipboard (" .. tostring(clip_info) .. ")"
            end
            if why ~= nil then
              msg = msg .. " and input prompt was unavailable (" .. tostring(why) .. ")"
            end
            rex.log("info", msg)
            return { empty = true, notice = msg }
          end
          text, source = val, "prompt"
        end
      end

      if M.is_blank(text) then
        local msg = "rex-markdown: nothing to render (Markdown text is empty)"
        rex.log("info", msg)
        return { empty = true, notice = msg }
      end

      local file = write_paste(text)
      local opened, out = pcall(open_file, ctx, file, args.renderer, { auto_reload = false, placement = args.placement })
      if not opened then
        -- No renderer or split: nothing shows this snapshot, and only a successful open prunes old ones.
        os.remove(file)
        error(out, 0)
      end
      -- Only once the new snapshot is on screen, so a failure never costs an older one.
      prune_pastes(M.dirname(file), M.basename(file))
      out.source = source
      return out
    end,
  }

  registered = true
end

-- Apply settings and register the actions. Call once from your init.lua: require("rex-markdown").setup{}
function M.setup(user, ctx)
  setup_prefix = (type(ctx) == "table" and type(ctx.prefix) == "string" and ctx.prefix ~= "") and ctx.prefix or nil
  config = M.configure(user)
  register()
  return M
end

return M
