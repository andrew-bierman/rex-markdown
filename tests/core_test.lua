-- Pure-Lua tests for the rex-markdown core: config merge, adapter table, command builder
-- and renderer resolution. No Rex server is involved.
--
-- Run from anywhere:  lua5.1 tests/core_test.lua   (LuaJIT works too)

local here = (arg and arg[0] or ""):match("^(.*)/tests/[^/]*$") or "."
package.path = here .. "/lua/?.lua;" .. here .. "/lua/?/init.lua;" .. package.path
local M = require("rex-markdown")

local failures, total = 0, 0

local function test(name, fn)
  total = total + 1
  local ok, err = pcall(fn)
  if ok then
    print("ok   " .. name)
  else
    failures = failures + 1
    print("FAIL " .. name .. "\n     " .. tostring(err))
  end
end

local function eq(got, want, label)
  if type(want) == "table" then
    assert(type(got) == "table", (label or "value") .. ": expected a table, got " .. type(got))
    assert(#got == #want, (label or "value") .. ": length " .. #got .. " ~= " .. #want
      .. "\n  got:  " .. table.concat(got, " | ") .. "\n  want: " .. table.concat(want, " | "))
    for i = 1, #want do eq(got[i], want[i], (label or "value") .. "[" .. i .. "]") end
  else
    assert(got == want, (label or "value") .. ": expected " .. tostring(want) .. ", got " .. tostring(got))
  end
end

local function raises(fn, pattern)
  local ok, err = pcall(fn)
  assert(not ok, "expected an error")
  assert(tostring(err):find(pattern, 1, true), "error " .. tostring(err) .. " does not mention " .. pattern)
end

-- A probe backed by a table of binary name -> absolute path.
local function probe_from(found)
  return function(adapter)
    local p = found[adapter.binary]
    if p then return p end
    return nil, "`" .. adapter.binary .. "` not found"
  end
end

local ALL = {
  rdxt = "/bin/rdxt", mdd = "/bin/mdd", bun = "/bin/bun", mdfried = "/bin/mdfried", glow = "/bin/glow",
  mdcat = "/bin/mdcat", bat = "/bin/bat", cat = "/bin/cat", watchexec = "/bin/watchexec",
}
local function without(t, ...)
  local c = {}
  for k, v in pairs(t) do c[k] = v end
  for _, k in ipairs({ ... }) do c[k] = nil end
  return c
end

local FILE = "/work/docs/PLAN.md"

-- Run fn with HOME replaced, restoring os.getenv even when fn raises.
local function with_home(value, fn)
  local previous = os.getenv
  rawset(os, "getenv", function(name)
    if name == "HOME" then return value end
    return previous(name)
  end)
  local ok, result = pcall(fn)
  rawset(os, "getenv", previous)
  if not ok then error(result, 0) end
  return result
end

-- Config -------------------------------------------------------------------

test("configure{} yields documented defaults and the default chain order", function()
  local cfg = M.configure()
  eq(cfg.renderers, { "bun", "glow", "mdfried", "mdcat", "bat", "cat" })
  eq(cfg.auto_reload, true)
  eq(cfg.glob, "*.md")
  eq(cfg.width, nil)
  eq(cfg.theme, nil)
  eq(cfg.root, nil)
  eq(#cfg.path_search, 0)
end)

test("a user renderers list replaces the chain, it does not append", function()
  eq(M.configure({ renderers = { "glow", "bat" } }).renderers, { "glow", "bat" })
end)

test("configure does not mutate the defaults between calls", function()
  M.configure({ renderers = { "bat" } })
  eq(M.configure().renderers[1], "bun")
end)

test("unknown renderer name raises and names it and the valid names", function()
  local ok, err = pcall(M.configure, { renderers = { "nope" } })
  assert(not ok)
  assert(tostring(err):find("nope", 1, true), err)
  assert(tostring(err):find("glow", 1, true), err)
  assert(tostring(err):find("mdfried", 1, true), err)
end)

test("auto_reload of the wrong type raises a type error naming the key", function()
  raises(function() M.configure({ auto_reload = "yes" }) end, "auto_reload")
end)

test("unknown setting raises and names it", function()
  raises(function() M.configure({ widht = 80 }) end, "widht")
end)

test("width 0 and nil are distinct, negative or fractional width is rejected", function()
  eq(M.configure({ width = 0 }).width, 0)
  eq(M.configure({}).width, nil)
  raises(function() M.configure({ width = -1 }) end, "width")
  raises(function() M.configure({ width = 80.5 }) end, "width")
end)

test("setup argument must be a table", function()
  raises(function() M.configure("glow") end, "table")
end)

-- Builder and resolution -----------------------------------------------------

test("glow without reload runs as a pager", function()
  local cfg = M.configure({ renderers = { "glow" }, auto_reload = false })
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE })
  assert(r.ok)
  eq(r.adapter, "glow")
  eq(r.argv, { "/bin/glow", "-p", FILE })
  eq(r.reload, false)
end)

test("glow with reload runs under watchexec and without the pager flag", function()
  local cfg = M.configure({ renderers = { "glow" } })
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE })
  eq(r.argv, { "/bin/watchexec", "-W", "/work/docs", "-f", "PLAN.md", "--shell=none",
    "--ignore-nothing", "-q", "-r", "--", "/bin/sh", "-c", M.CLEAR_THEN_EXEC, "sh", "/bin/glow", FILE })
  eq(r.reload, true)
end)

test("watchexec watches the resolved target and the renderer reads the opened path", function()
  local file = "/work/links/my notes.md"
  local cfg = M.configure({ renderers = { "glow" } })
  local r = M.resolve(cfg, probe_from(ALL), {
    file = file,
    resolve_watch_path = function(opened)
      eq(opened, file)
      return "/work/my docs/source file.md"
    end,
  })
  eq(r.argv, { "/bin/watchexec", "-W", "/work/my docs", "-f", "source file.md", "--shell=none",
    "--ignore-nothing", "-q", "-r", "--", "/bin/sh", "-c", M.CLEAR_THEN_EXEC, "sh", "/bin/glow", file })
end)

test("failed target resolution watches the opened path", function()
  local cfg = M.configure({ renderers = { "glow" } })
  local called = false
  local r = M.resolve(cfg, probe_from(ALL), {
    file = FILE,
    resolve_watch_path = function()
      called = true
      return nil
    end,
  })
  assert(called)
  eq(r.argv, M.resolve(cfg, probe_from(ALL), { file = FILE }).argv)
end)

test("target basenames starting with - or @ use an attached watchexec filter value", function()
  local cfg = M.configure({ renderers = { "glow" } })
  for _, name in ipairs({ "-source.md", "@source.md" }) do
    local r = M.resolve(cfg, probe_from(ALL), {
      file = FILE,
      resolve_watch_path = function() return "/work/target/" .. name end,
    })
    eq(r.argv, { "/bin/watchexec", "-W", "/work/target", "--filter=" .. name, "--shell=none",
      "--ignore-nothing", "-q", "-r", "--", "/bin/sh", "-c", M.CLEAR_THEN_EXEC, "sh", "/bin/glow", FILE })
  end
end)

test("watchexec escapes filter syntax in names", function()
  local cfg = M.configure({ renderers = { "glow" } })
  for name, escaped in pairs({ ["notes[1].md"] = "notes\\[1\\].md", ["notes\\1.md"] = "notes\\\\1.md",
                               ["notes.md  "] = "notes.md\\ \\ ", ["!a*?{b}.md"] = "\\!a\\*\\?\\{b\\}.md" }) do
    local r = M.resolve(cfg, probe_from(ALL), {
      file = FILE,
      resolve_watch_path = function() return "/work/target/" .. name end,
    })
    eq({ r.argv[2], r.argv[3], r.argv[4], r.argv[5] }, { "-W", "/work/target", "-f", escaped })
  end
end)

test("watchexec watches a name ending in a tab or newline directly", function()
  local cfg = M.configure({ renderers = { "glow" } })
  for _, target in ipairs({ "/work/target/notes\t", "/work/target/notes\n" }) do
    local r = M.resolve(cfg, probe_from(ALL), {
      file = FILE,
      resolve_watch_path = function() return target end,
    })
    eq(r.argv, { "/bin/watchexec", "-w", target, "--shell=none", "--ignore-nothing", "-q", "-r", "--", "/bin/sh", "-c", M.CLEAR_THEN_EXEC, "sh",
      "/bin/glow", FILE })
  end
end)

test("mdfried reloads by itself with --watch and gets no watchexec wrapper", function()
  local cfg = M.configure({ renderers = { "mdfried" } })
  local r = M.resolve(cfg, probe_from(ALL), {
    file = FILE,
    has_font_family = true,
    resolve_watch_path = function() error("built-in reload does not need target resolution") end,
  })
  eq(r.argv, { "/bin/mdfried", "--watch", FILE })
  eq(r.reload, true)
end)

test("mdfried without auto_reload gets no --watch", function()
  local cfg = M.configure({ renderers = { "mdfried" }, auto_reload = false })
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE, has_font_family = true })
  eq(r.argv, { "/bin/mdfried", FILE })
  eq(r.reload, false)
end)

test("renderer without reload and no watchexec opens without a wrapper and says reload is off", function()
  local cfg = M.configure({ renderers = { "glow" } })
  local r = M.resolve(cfg, probe_from(without(ALL, "watchexec")), {
    file = FILE,
    resolve_watch_path = function() error("without watchexec there is no watch path to resolve") end,
  })
  assert(r.ok)
  eq(r.argv, { "/bin/glow", "-p", FILE })
  eq(r.reload, false)
  assert(r.reload_note and r.reload_note:find("watchexec", 1, true), tostring(r.reload_note))
end)

test("mdfried first but no font_family is skipped with a reason naming font_family", function()
  local cfg = M.configure({ renderers = { "mdfried", "glow" }, auto_reload = false })
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE, has_font_family = false })
  eq(r.adapter, "glow")
  eq(#r.skipped, 1)
  eq(r.skipped[1].name, "mdfried")
  assert(r.skipped[1].reason:find("font_family", 1, true), r.skipped[1].reason)
end)

test("width is passed only where a width flag is documented", function()
  local cfg = M.configure({ renderers = { "glow", "mdcat", "bat", "mddog", "rdxt" }, width = 100, auto_reload = false })
  local function run(name, found)
    local c = M.configure({ renderers = { name }, width = 100, auto_reload = false })
    return M.resolve(c, probe_from(found or ALL), { file = FILE })
  end
  eq(run("glow").argv, { "/bin/glow", "-p", "-w", "100", FILE })
  eq(run("mdcat").argv, { "/bin/mdcat", "--columns", "100", FILE })
  eq(run("bat").argv, { "/bin/bat", "--paging=never", "-l", "markdown", "--terminal-width", "100", FILE })
  eq(run("mddog").argv, { "/bin/mdd", FILE })
  eq(run("rdxt").argv, { "/bin/rdxt", FILE })
  assert(cfg)
end)

test("width 0 reaches glow (documented as no wrapping) but is dropped for mdcat", function()
  local g = M.resolve(M.configure({ renderers = { "glow" }, width = 0, auto_reload = false }), probe_from(ALL), { file = FILE })
  eq(g.argv, { "/bin/glow", "-p", "-w", "0", FILE })
  local m = M.resolve(M.configure({ renderers = { "mdcat" }, width = 0, auto_reload = false }), probe_from(ALL), { file = FILE })
  eq(m.argv, { "/bin/mdcat", FILE })
end)

test("theme goes to glow and bat only", function()
  local g = M.resolve(M.configure({ renderers = { "glow" }, theme = "dracula", auto_reload = false }), probe_from(ALL), { file = FILE })
  eq(g.argv, { "/bin/glow", "-p", "-s", "dracula", FILE })
  local b = M.resolve(M.configure({ renderers = { "bat" }, theme = "ansi", auto_reload = false }), probe_from(ALL), { file = FILE })
  eq(b.argv, { "/bin/bat", "--paging=never", "-l", "markdown", "--theme", "ansi", FILE })
  local c = M.resolve(M.configure({ renderers = { "mdcat" }, theme = "ansi", auto_reload = false }), probe_from(ALL), { file = FILE })
  eq(c.argv, { "/bin/mdcat", FILE })
end)

test("every renderer missing: skip list covers every adapter in chain order, nothing chosen", function()
  local cfg = M.configure()
  local r = M.resolve(cfg, probe_from({}), { file = FILE, has_font_family = true })
  assert(not r.ok)
  eq(#r.skipped, 6)
  local names = {}
  for i, s in ipairs(r.skipped) do names[i] = s.name end
  eq(names, { "bun", "glow", "mdfried", "mdcat", "bat", "cat" })
end)

test("a path with spaces stays one argv element, also inside the watchexec wrapper", function()
  local file = "/work/my docs/Read Me.md"
  local cfg = M.configure({ renderers = { "glow" } })
  local r = M.resolve(cfg, probe_from(ALL), { file = file })
  eq(r.argv[3], "/work/my docs")
  eq(r.argv[5], "Read Me.md")
  eq(r.argv[#r.argv], file)
  local p = M.resolve(M.configure({ renderers = { "glow" }, auto_reload = false }), probe_from(ALL), { file = file })
  eq(p.argv, { "/bin/glow", "-p", file })
end)

test("the first usable renderer in the chain wins and earlier skips are reported in order", function()
  local cfg = M.configure({ renderers = { "rdxt", "mddog", "glow" }, auto_reload = false })
  local r = M.resolve(cfg, probe_from(without(ALL, "rdxt", "mdd")), { file = FILE })
  eq(r.adapter, "glow")
  eq(r.skipped[1].name, "rdxt")
  eq(r.skipped[2].name, "mddog")
end)

test("a forced renderer is used alone and never falls back", function()
  local cfg = M.configure()
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE, only = "bat" })
  eq(r.adapter, "bat")
  eq(#r.skipped, 0)
  local miss = M.resolve(cfg, probe_from(without(ALL, "bat")), { file = FILE, only = "bat" })
  assert(not miss.ok)
  eq(#miss.skipped, 1)
end)

test("forcing an unknown renderer raises and names the valid ones", function()
  local cfg = M.configure()
  local ok, err = pcall(M.resolve, cfg, probe_from(ALL), { file = FILE, only = "nope" })
  assert(not ok)
  assert(tostring(err):find("nope", 1, true) and tostring(err):find("glow", 1, true), err)
end)

test("a renderer outside the user's chain can still be forced", function()
  local cfg = M.configure({ renderers = { "glow" } })
  eq(M.resolve(cfg, probe_from(ALL), { file = FILE, only = "cat", }).adapter, "cat")
end)

test("rdxt and mddog are always live, so they report reload on", function()
  local r = M.resolve(M.configure({ renderers = { "rdxt" } }), probe_from(ALL), { file = FILE })
  eq(r.reload, true)
end)

test("a file name with glob characters is watched through an escaped filter", function()
  local file = "/work/notes[1].md"
  local r = M.resolve(M.configure({ renderers = { "glow" } }), probe_from(ALL), { file = file })
  eq(r.argv, { "/bin/watchexec", "-W", "/work", "-f", "notes\\[1\\].md", "--shell=none", "--ignore-nothing", "-q", "-r", "--", "/bin/sh", "-c", M.CLEAR_THEN_EXEC, "sh", "/bin/glow", file })
end)

test("the notice names the renderer, reload state and every skip", function()
  local cfg = M.configure({ renderers = { "rdxt", "glow" } })
  local r = M.resolve(cfg, probe_from(without(ALL, "rdxt")), { file = FILE })
  local notice = M.format_notice(r, FILE)
  assert(notice:find("PLAN.md", 1, true) and notice:find("glow", 1, true), notice)
  assert(notice:find("reload on (watchexec)", 1, true), notice)
  assert(notice:find("rdxt (`rdxt` not found)", 1, true), notice)
end)

test("the notice says reload is off and why when watchexec is missing", function()
  local r = M.resolve(M.configure({ renderers = { "glow" } }), probe_from(without(ALL, "watchexec")), { file = FILE })
  assert(M.format_notice(r, FILE):find("reload is off", 1, true))
end)

test("the failure message lists every renderer tried", function()
  local r = M.resolve(M.configure({ renderers = { "rdxt", "glow" } }), probe_from({}), { file = FILE })
  local msg = M.format_failure(r, FILE)
  assert(msg:find("rdxt", 1, true) and msg:find("glow", 1, true), msg)
end)

test("an action context with a server is remote", function()
  eq(M.is_remote({ server = "mac-mini" }), true)
  eq(M.is_remote({ session_id = "s" }), false)
end)

test("watchexec always gets --shell=none before -- so file names are never shell-parsed", function()
  local file = "/work/a b;touch PWNED $(touch PWNED2).md"
  local r = M.resolve(M.configure({ renderers = { "glow" } }), probe_from(ALL), { file = file })
  local shell_at, dash_at
  for i, v in ipairs(r.argv) do
    if v == "--shell=none" then shell_at = i end
    if v == "--" and not dash_at then dash_at = i end
  end
  assert(shell_at and dash_at and shell_at < dash_at, table.concat(r.argv, " | "))
  eq(r.argv[#r.argv], file)
end)

test("cat probes with a portable argument, not --version", function()
  eq(M.adapters.cat.probe_args, { "/dev/null" })
end)

test("rdxt and mddog are opt-in but still valid and forceable", function()
  local r = M.resolve(M.configure({ renderers = { "rdxt", "glow" } }), probe_from(ALL), { file = FILE })
  eq(r.adapter, "rdxt")
  eq(M.resolve(M.configure(), probe_from(ALL), { file = FILE, only = "mddog" }).adapter, "mddog")
end)

test("expand_home handles ~, ~/x and leaves other paths alone", function()
  eq(M.expand_home("~", "/h"), "/h")
  eq(M.expand_home("~/x", "/h"), "/h/x")
  eq(M.expand_home("/a/~", "/h"), "/a/~")
  eq(M.expand_home("~bob/x", "/h"), "~bob/x")
  eq(M.expand_home("~", ""), "~")
  eq(M.expand_home("~/x", ""), "~/x")
  eq(M.expand_home("~/x", "."), "~/x")
  eq(M.expand_home("~/x", "relative/home"), "~/x")
end)

test("empty or relative HOME never expands ~ to / or beside the program", function()
  for _, fake in ipairs({ "", ".", "relative/home" }) do
    with_home(fake, function()
      raises(function() M.configure({ root = "~/docs" }) end, "root")
      local cfg = M.configure({ bin = "~/bin/rxm", path_search = { "~/tools" } })
      eq(cfg.bin, "~/bin/rxm")
      eq(cfg.path_search, { "~/tools" })
    end)
  end
end)

test("root and path_search expand ~, and a relative root is rejected", function()
  with_home("/home/test", function()
    eq(M.configure({ root = "~/x" }).root, "/home/test/x")
    eq(M.configure({ path_search = { "~/bin" } }).path_search, { "/home/test/bin" })
    raises(function() M.configure({ root = "docs" }) end, "root")
  end)
end)

-- File ordering ---------------------------------------------------------------

test("sort_files puts plans and top-level docs first, then the rest alphabetically", function()
  local sorted = M.sort_files({
    "src/zeta/notes.md", "docs/PLAN.md", "README.md", "AGENTS.md", "docs/design.md", "src/alpha/notes.md",
  })
  eq(sorted, { "AGENTS.md", "README.md", "docs/PLAN.md", "docs/design.md", "src/alpha/notes.md", "src/zeta/notes.md" })
end)

-- Small helpers ---------------------------------------------------------------

test("dirname and basename split on the last slash", function()
  eq(M.dirname("/a/b/c.md"), "/a/b")
  eq(M.dirname("/c.md"), "/")
  eq(M.basename("/a/b/c.md"), "c.md")
end)

test("search_dirs includes Homebrew and user-local bins under minimal launchd PATH", function()
  local dirs = M.search_dirs(M.configure(), "/usr/bin:/bin", "/Users/test")
  local has = {}
  for _, d in ipairs(dirs) do has[d] = true end
  assert(has["/opt/homebrew/bin"], "missing /opt/homebrew/bin")
  assert(has["/usr/local/bin"], "missing /usr/local/bin")
  assert(has["/Users/test/.local/bin"], "missing ~/.local/bin")
  assert(has["/Users/test/.cargo/bin"], "missing ~/.cargo/bin")
  assert(has["/Users/test/.bun/bin"], "missing ~/.bun/bin")
  assert(has["/Users/test/.local/share/mise/shims"], "missing mise shims")
  assert(has["/usr/bin"] and has["/bin"], "missing system bins")
end)

-- Paste helpers ---------------------------------------------------------------

test("resolve with opts.auto_reload = false skips watchexec even when cfg.auto_reload is true", function()
  local cfg = M.configure({ renderers = { "glow" }, auto_reload = true })
  local r = M.resolve(cfg, probe_from(ALL), {
    file = FILE,
    auto_reload = false,
    resolve_watch_path = function() error("disabled reload does not need target resolution") end,
  })
  assert(r.ok)
  eq(r.argv, { "/bin/glow", "-p", FILE })
  eq(r.reload, false)
  eq(r.reload_note, nil)
end)

test("is_blank distinguishes empty/whitespace from markdown content", function()
  eq(M.is_blank(nil), true)
  eq(M.is_blank(""), true)
  eq(M.is_blank("   \n\t\r  "), true)
  eq(M.is_blank("# Title"), false)
end)

test("paste_dir lives under ~/.cache/rex-markdown/pastes and paste_filename formats timestamps", function()
  eq(M.paste_dir("/Users/test"), "/Users/test/.cache/rex-markdown/pastes")
  eq(M.paste_dir(""), nil)
  eq(M.paste_dir("."), nil)
  eq(M.paste_dir("relative/home"), nil)
  local name = M.paste_filename(0)
  eq(name, "paste-19700101-000000.md")
  eq(M.paste_filename(0, 2), "paste-19700101-000000-02.md")
end)

test("files_to_prune keeps at most max_files newest pastes and ignores unrelated files", function()
  local names = { "README.md", "notes.txt" }
  for i = 1, 23 do
    names[#names + 1] = string.format("paste-20261210-0400%02d.md", i)
  end
  local drop = M.files_to_prune(names, 20)
  eq(drop, {
    "paste-20261210-040001.md",
    "paste-20261210-040002.md",
    "paste-20261210-040003.md",
  })
  eq(M.files_to_prune({ "paste-20261210-040001.md", "paste-20261210-040002.md" }, 20), {})
end)

test("read_clipboard uses pbpaste on macOS and passes exact argv", function()
  local got_argv
  local text, tool = M.read_clipboard(
    function(bin) return bin == "pbpaste" and "/usr/bin/pbpaste" or nil end,
    function(argv)
      got_argv = argv
      return { ok = true, stdout = "# From clipboard\n", stderr = "", code = 0 }
    end
  )
  eq(got_argv, { "/usr/bin/pbpaste" })
  eq(text, "# From clipboard\n")
  eq(tool, "pbpaste")
end)

test("read_clipboard falls through failing wl-paste to xclip on Linux", function()
  local calls = {}
  local bins = { ["wl-paste"] = "/usr/bin/wl-paste", xclip = "/usr/bin/xclip", xsel = "/usr/bin/xsel" }
  local text, tool = M.read_clipboard(
    function(bin) return bins[bin] end,
    function(argv)
      calls[#calls + 1] = argv
      if argv[1] == "/usr/bin/wl-paste" then
        return { ok = false, stdout = "", stderr = "WAYLAND_DISPLAY not set", code = 1 }
      end
      return { ok = true, stdout = "# From X11", stderr = "", code = 0 }
    end
  )
  eq(calls[1], { "/usr/bin/wl-paste", "--no-newline", "--type", "text" })
  eq(calls[2], { "/usr/bin/xclip", "-o", "-selection", "clipboard" })
  eq(text, "# From X11")
  eq(tool, "xclip")
end)

test("read_clipboard reports a clear reason when no clipboard tool is available", function()
  local text, reason = M.read_clipboard(function() return nil end, function() error("should not run") end)
  eq(text, nil)
  assert(reason:find("pbpaste", 1, true) and reason:find("wl-paste", 1, true), tostring(reason))
end)

test("clipboard_exec_argv wraps pbpaste with LC_CTYPE=UTF-8 when /usr/bin/env is available", function()
  eq(M.clipboard_exec_argv({ "/usr/bin/pbpaste" }, true), { "/usr/bin/env", "LC_CTYPE=UTF-8", "/usr/bin/pbpaste" })
  eq(M.clipboard_exec_argv({ "/tmp/stub/pbpaste" }, true), { "/usr/bin/env", "LC_CTYPE=UTF-8", "/tmp/stub/pbpaste" })
  eq(M.clipboard_exec_argv({ "/usr/bin/pbpaste" }, false), { "/usr/bin/pbpaste" })
  eq(M.clipboard_exec_argv({ "/usr/bin/wl-paste", "--no-newline" }, true), { "/usr/bin/wl-paste", "--no-newline" })
end)

test("files_to_prune orders same-second paste before suffixed pastes", function()
  local names = {
    "paste-20261210-040000-02.md",
    "paste-20261210-040000-01.md",
    "paste-20261210-040000.md",
  }
  eq(M.files_to_prune(names, 2), { "paste-20261210-040000.md" })
  eq(M.files_to_prune(names, 1), { "paste-20261210-040000.md", "paste-20261210-040000-01.md" })
end)

test("paths with quotes, spaces, and non-markdown extensions stay intact in argv", function()
  local cfg = M.configure{ renderers = { "bat", "cat" }, auto_reload = false }
  local special = [[/tmp/my "quoted" 'dir'/notes.txt]]
  local r = M.resolve(cfg, probe_from{ bat = "/usr/bin/bat", cat = "/bin/cat" }, { file = special })
  eq(r.ok, true)
  eq(r.adapter, "bat")
  eq(r.argv, { "/usr/bin/bat", "--paging=never", "-l", "markdown", special })
end)

-- Bun adapter -----------------------------------------------------------------

test("bun with reload runs under watchexec with stdout Bun.markdown.ansi script", function()
  local cfg = M.configure({ renderers = { "bun" } })
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE })
  assert(r.ok)
  eq(r.adapter, "bun")
  eq(r.reload, true)
  eq(r.reload_via, "watchexec")
  eq(r.argv, {
    "/bin/watchexec", "-W", "/work/docs", "-f", "PLAN.md", "--shell=none",
    "--ignore-nothing", "-q", "-r", "--", "/bin/sh", "-c", M.CLEAR_THEN_EXEC, "sh", "/bin/bun",
    "--config=/dev/null", "--env-file=/dev/null", "-e", M.adapters.bun.watch_flags[2], FILE,
  })
end)

test("bun without reload or watchexec runs via less -R pager when present and stdout fallback otherwise", function()
  local cfg = M.configure({ renderers = { "bun" }, auto_reload = false })
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE })
  assert(r.ok)
  eq(r.adapter, "bun")
  eq(r.reload, false)
  eq(r.argv[1], "/bin/bun")
  eq({ r.argv[2], r.argv[3], r.argv[4] }, { "--config=/dev/null", "--env-file=/dev/null", "-e" })
  assert(r.argv[5]:find('Bun.which("less", { PATH:', 1, true) and r.argv[5]:find("-R", 1, true) and r.argv[5]:find("process.stdout.write(out)", 1, true), r.argv[5])
  eq(r.argv[6], FILE)
  local wide = M.resolve(M.configure({ renderers = { "bun" }, auto_reload = false, width = 100 }), probe_from(ALL), { file = FILE })
  eq({ wide.argv[6], wide.argv[7] }, { "100", FILE })

  local no_wx = M.resolve(M.configure({ renderers = { "bun" } }), probe_from(without(ALL, "watchexec")), { file = FILE })
  assert(no_wx.ok)
  eq(no_wx.reload, false)
  assert(no_wx.reload_note and no_wx.reload_note:find("watchexec", 1, true))
  eq(no_wx.argv, r.argv)
end)

test("default chain falls back from bun to glow when bun probe fails", function()
  local cfg = M.configure({ auto_reload = false })
  local r = M.resolve(cfg, function(adapter)
    if adapter.binary == "bun" then
      return nil, "`/bin/bun` is present but does not run (exit 1)"
    end
    return probe_from(ALL)(adapter)
  end, { file = FILE })
  assert(r.ok)
  eq(r.adapter, "glow")
  eq(#r.skipped, 1)
  eq(r.skipped[1].name, "bun")
  assert(r.skipped[1].reason:find("does not run", 1, true), r.skipped[1].reason)
end)

test("renderer=bun override forces bun and does not fall back", function()
  local cfg = M.configure()
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE, only = "bun", auto_reload = false })
  assert(r.ok)
  eq(r.adapter, "bun")
  eq(#r.skipped, 0)
  local miss = M.resolve(cfg, probe_from(without(ALL, "bun")), { file = FILE, only = "bun" })
  assert(not miss.ok)
  eq(#miss.skipped, 1)
  eq(miss.skipped[1].name, "bun")
end)

-- PixelGUI mode & Amber search_dirs -------------------------------------------

test("configure defaults renderer=tui, transparent=true, bin=nil and validates them", function()
  local cfg = M.configure()
  eq(cfg.renderer, "tui")
  eq(cfg.transparent, true)
  eq(cfg.bin, nil)

  local custom = M.configure({ renderer = "pixel", transparent = false, bin = "~/bin/rxm-pixel" })
  eq(custom.renderer, "pixel")
  eq(custom.transparent, false)
  local home = os.getenv("HOME") or ""
  eq(custom.bin, home .. "/bin/rxm-pixel")

  eq(M.configure({ renderer = "auto" }).renderer, "auto")
  raises(function() M.configure({ renderer = "bogus" }) end, "renderer")
  raises(function() M.configure({ transparent = "yes" }) end, "transparent")
  raises(function() M.configure({ bin = 123 }) end, "bin")
end)

test("search_dirs includes Amber and plugin prefix bin directories", function()
  local dirs = M.search_dirs(M.configure(), "/usr/bin:/bin", "/Users/test", {
    amber_prefix = "/opt/amber",
    xdg_data_home = "/Users/test/.xdg",
    prefix = "/Users/test/.local/share/rex/plugins/rex-markdown",
  })
  local has = {}
  for _, d in ipairs(dirs) do has[d] = true end
  assert(has["/opt/amber/bin"], "missing AMBER_PREFIX/bin")
  assert(has["/Users/test/.xdg/rex/plugins/.amber/bin"], "missing XDG_DATA_HOME/rex/plugins/.amber/bin")
  assert(has["/Users/test/.local/share/rex/plugins/.amber/bin"], "missing HOME/.local/share/rex/plugins/.amber/bin")
  assert(has["/Users/test/.local/share/rex/plugins/rex-markdown/bin"], "missing ctx.prefix/bin")
end)

test("resolve_pixel builds open argv with --transparent and sse reload", function()
  local cfg = M.configure({ renderer = "pixel" })
  local found = without(ALL)
  found["rex-markdown-pixel"] = "/opt/bin/rex-markdown-pixel"
  local r = M.resolve(cfg, probe_from(found), { file = FILE })
  assert(r.ok)
  eq(r.adapter, "pixel")
  eq(r.path, "/opt/bin/rex-markdown-pixel")
  eq(r.argv, { "/opt/bin/rex-markdown-pixel", "open", FILE, "--transparent" })
  eq(r.reload, true)
  eq(r.reload_via, "sse")
  eq(#r.skipped, 0)
end)

test("resolve_pixel respects transparent=false, auto_reload=false, and custom bin", function()
  local cfg = M.configure({ renderer = "pixel", transparent = false, auto_reload = false, bin = "/custom/rxm-px" })
  local r = M.resolve(cfg, probe_from({ ["/custom/rxm-px"] = "/custom/rxm-px" }), { file = FILE })
  assert(r.ok)
  eq(r.adapter, "pixel")
  eq(r.argv, { "/custom/rxm-px", "open", FILE, "--no-watch" })
  eq(r.reload, false)
  eq(r.reload_via, nil)
end)

test("resolve_pixel forwards cfg.theme and opts.theme via --theme", function()
  local found = without(ALL)
  found["rex-markdown-pixel"] = "/opt/bin/rex-markdown-pixel"

  local cfg = M.configure({ renderer = "pixel", theme = "tokyo-night" })
  local r1 = M.resolve(cfg, probe_from(found), { file = FILE })
  assert(r1.ok)
  eq(r1.argv, { "/opt/bin/rex-markdown-pixel", "open", FILE, "--transparent", "--theme", "tokyo-night" })

  local r2 = M.resolve(cfg, probe_from(found), { file = FILE, theme = "nord" })
  assert(r2.ok)
  eq(r2.argv, { "/opt/bin/rex-markdown-pixel", "open", FILE, "--transparent", "--theme", "nord" })
end)

test("renderer=pixel fails without falling back when pixel binary is missing", function()
  local cfg = M.configure({ renderer = "pixel" })
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE })
  assert(not r.ok)
  eq(#r.skipped, 1)
  eq(r.skipped[1].name, "pixel")
end)

test("renderer=auto prefers pixel when available and falls back to TUI chain when missing", function()
  local cfg = M.configure({ renderer = "auto" })
  local with_pixel = without(ALL)
  with_pixel["rex-markdown-pixel"] = "/opt/bin/rex-markdown-pixel"
  local r1 = M.resolve(cfg, probe_from(with_pixel), { file = FILE })
  assert(r1.ok)
  eq(r1.adapter, "pixel")

  local r2 = M.resolve(cfg, probe_from(ALL), { file = FILE })
  assert(r2.ok)
  eq(r2.adapter, "bun")
  eq(#r2.skipped, 1)
  eq(r2.skipped[1].name, "pixel")
end)

test("per-action renderer=pixel, auto, tui overrides work as expected", function()
  local cfg = M.configure({ renderer = "tui", auto_reload = false })
  local with_pixel = without(ALL)
  with_pixel["rex-markdown-pixel"] = "/opt/bin/rex-markdown-pixel"

  local r_pixel = M.resolve(cfg, probe_from(with_pixel), { file = FILE, only = "pixel" })
  assert(r_pixel.ok)
  eq(r_pixel.adapter, "pixel")
  eq(r_pixel.argv, { "/opt/bin/rex-markdown-pixel", "open", FILE, "--transparent", "--no-watch" })

  local r_auto = M.resolve(cfg, probe_from(ALL), { file = FILE, only = "auto" })
  assert(r_auto.ok)
  eq(r_auto.adapter, "bun")
  eq(r_auto.skipped[1].name, "pixel")

  local r_tui = M.resolve(M.configure({ renderer = "pixel", auto_reload = false }), probe_from(with_pixel), { file = FILE, only = "tui" })
  assert(r_tui.ok)
  eq(r_tui.adapter, "bun")
end)

-- Placement & panel_bounds -----------------------------------------------------

test("configure defaults placement=auto, panel_bounds={0.1,0.06,0.8,0.88} and validates them", function()
  local cfg = M.configure()
  eq(cfg.placement, "auto")
  eq(cfg.panel_bounds, { 0.1, 0.06, 0.8, 0.88 })

  eq(M.configure({ placement = "panel" }).placement, "panel")
  eq(M.configure({ placement = "split" }).placement, "split")
  eq(M.configure({ panel_bounds = { 0, 0, 1, 1 } }).panel_bounds, { 0, 0, 1, 1 })

  raises(function() M.configure({ placement = "floating" }) end, "placement")
  raises(function() M.configure({ placement = 123 }) end, "placement")
  raises(function() M.configure({ panel_bounds = "0,0,1,1" }) end, "panel_bounds")
  raises(function() M.configure({ panel_bounds = { 0.1, 0.1, 0.5 } }) end, "panel_bounds")
  raises(function() M.configure({ panel_bounds = { 0.1, 0.1, "0.5", 0.5 } }) end, "panel_bounds")
  raises(function() M.configure({ panel_bounds = { -0.1, 0.1, 0.5, 0.5 } }) end, "panel_bounds")
  raises(function() M.configure({ panel_bounds = { 0.1, -0.1, 0.5, 0.5 } }) end, "panel_bounds")
  raises(function() M.configure({ panel_bounds = { 0.1, 0.1, 0, 0.5 } }) end, "panel_bounds")
  -- NaN fails every comparison, so a negated range check would let it through.
  local nan = 0 / 0
  for i = 1, 4 do
    local bounds = { 0.1, 0.1, 0.5, 0.5 }
    bounds[i] = nan
    raises(function() M.configure({ panel_bounds = bounds }) end, "panel_bounds")
  end
  raises(function() M.configure({ panel_bounds = { 0.1, 0.1, 0.5, 0 } }) end, "panel_bounds")
  raises(function() M.configure({ panel_bounds = { 0.5, 0.1, 0.6, 0.5 } }) end, "panel_bounds")
  raises(function() M.configure({ panel_bounds = { 0.1, 0.5, 0.5, 0.6 } }) end, "panel_bounds")
end)

test("resolve_placement chooses panel or split from config, adapter, and override", function()
  local auto_cfg = M.configure({ placement = "auto" })
  eq(M.resolve_placement(auto_cfg, "pixel"), "panel")
  eq(M.resolve_placement(auto_cfg, "glow"), "split")
  eq(M.resolve_placement(auto_cfg, "bun"), "split")

  local panel_cfg = M.configure({ placement = "panel" })
  eq(M.resolve_placement(panel_cfg, "glow"), "panel")
  eq(M.resolve_placement(panel_cfg, "pixel"), "panel")

  local split_cfg = M.configure({ placement = "split" })
  eq(M.resolve_placement(split_cfg, "pixel"), "split")
  eq(M.resolve_placement(split_cfg, "glow"), "split")

  -- Per-action override takes precedence
  eq(M.resolve_placement(split_cfg, "pixel", "panel"), "panel")
  eq(M.resolve_placement(split_cfg, "pixel", "auto"), "panel")
  eq(M.resolve_placement(split_cfg, "glow", "auto"), "split")
  eq(M.resolve_placement(panel_cfg, "pixel", "split"), "split")

  -- Invalid override raises
  raises(function() M.resolve_placement(auto_cfg, "pixel", "bogus") end, "placement")
  raises(function() M.resolve_placement(auto_cfg, "pixel", 42) end, "placement")
end)

test("glow pages only when a pager can start, or the pane would show an error instead of the file", function()
  local function argv(has_pager)
    return M.resolve(M.configure({ renderers = { "glow" }, auto_reload = false }), probe_from(ALL), {
      file = FILE, has_pager = function() return has_pager end,
    }).argv
  end
  eq(argv(true), { "/bin/glow", "-p", FILE })
  eq(argv(false), { "/bin/glow", FILE })
end)

test("search_dirs drops relative entries, which would resolve inside the document's directory", function()
  local cfg = M.configure({ path_search = { "tools", "/abs/tools" } })
  local dirs = M.search_dirs(cfg, ".:node_modules/.bin:/server/bin", "/home/u", { amber_prefix = "", xdg_data_home = "" })
  local seen = {}
  for _, dir in ipairs(dirs) do
    assert(dir:sub(1, 1) == "/", "relative directory searched: " .. dir)
    seen[dir] = true
  end
  assert(seen["/abs/tools"] and seen["/server/bin"], "absolute entries were dropped")
end)

test("an opened symlink is watched beside its target, and a leading # is escaped", function()
  local r = M.resolve(M.configure({ renderers = { "glow" } }), probe_from(ALL), {
    file = "/work/links/a.md", resolve_watch_path = function() return "/work/docs/#b.md", true end,
  })
  local watch = {}
  for i = 2, 9 do watch[#watch + 1] = r.argv[i] end
  eq(watch, { "-W", "/work/docs", "-f", "\\#b.md", "-W", "/work/links", "-f", "a.md" })
end)

test("files_to_prune never drops the new paste or files the user named", function()
  local names = { "paste-notes.md", "paste-20260101-000000.md", "paste-20990101-000000.md", "paste-20990101-000000-01.md" }
  eq(M.files_to_prune(names, 2, "paste-20260101-000000.md"), { "paste-20990101-000000.md" })
  eq(M.files_to_prune({ "paste-a.md", "paste-b.md" }, 1), {})
end)

test("is_utf8 accepts real names and rejects stray, overlong, surrogate and truncated bytes", function()
  for _, good in ipairs({ "", "plan.md", "caf\195\169.md", "\226\130\172.md", "\240\159\154\128.md" }) do
    assert(M.is_utf8(good), good)
  end
  for _, bad in ipairs({ "caf\233.md", "\128", "\192\175", "\224\128\128", "\237\160\128", "\244\144\128\128", "\226\130", "\255" }) do
    assert(not M.is_utf8(bad), "accepted invalid bytes")
  end
end)

test("first_line drops terminal escapes and never cuts a character in half", function()
  eq(M.first_line("\27[1;31mError:\27[0m no\r\nmore", 90), "Error: no")
  eq(M.first_line("\27]8;;https://x\27\\link\27]8;;\27\\ \27]0;title\7end", 90), "link end")
  eq(M.first_line("\27[0m\n\nsecond", 90), "second")
  eq(M.first_line("x" .. ("é"):rep(50), 90), "x" .. ("é"):rep(44) .. "...")
  eq(M.first_line(("é"):rep(45), 90), ("é"):rep(45))
  eq(M.first_line("\27[0m\n", 90), nil)
  eq(M.first_line(nil, 90), nil)
end)

test("launch_argv wraps non-sh commands so mise shims never receive a leading - in argv[0]", function()
  local bun_cmd = { "/home/user/.local/share/mise/shims/bun", "--config=/dev/null", "-e", "script", "/tmp/a.md" }
  eq(M.launch_argv(bun_cmd), {
    "/bin/sh", "-c", 'exec "$@"', "sh",
    "/home/user/.local/share/mise/shims/bun", "--config=/dev/null", "-e", "script", "/tmp/a.md",
  })
  local sh_cmd = { "/bin/sh", "-c", "echo ok" }
  eq(M.launch_argv(sh_cmd), sh_cmd)
end)

test("pick_items stops at the item limit and before the byte limit", function()
  local files = {}
  for i = 1, 50 do files[i] = "docs/" .. string.rep('"', 100) .. i .. ".md" end
  eq(#M.pick_items("/repo", files, 10, 500000), 10)
  -- Every quote doubles in JSON and the name is sent twice, so one item is over 400 bytes.
  local few = #M.pick_items("/repo", files, 2000, 2000)
  assert(few >= 1 and few <= 4, "got " .. few)
  local item = M.pick_items("/repo", { "top.md", "a/b.md" }, 2000, 500000)
  eq(item[1].subtitle, nil)
  eq(item[2], { id = "/repo/a/b.md", title = "b.md", subtitle = "a", icon = "document" })
end)

test("pixel is probed for its GUI runtime, not only its binary", function()
  local seen
  M.resolve_pixel(M.configure({}), function(adapter) seen = adapter.probe_args end, { file = FILE })
  eq(seen, { "--version", "--require-runtime" })
end)

test("list_args keeps a colon out of the ripgrep type, which rejects it, and filters by glob instead", function()
  local lists, drop_hidden = M.list_args("note:*.md")
  eq(#lists, 2)
  eq(lists[1], { "--type-add", "rxm:*", "-t", "rxm" })
  eq(lists[2], { "-g", "note:*.md" })
  eq(drop_hidden, true)
  lists, drop_hidden = M.list_args(".note:*.md")
  eq(lists[2], { "-g", ".note:*.md" })
  eq(drop_hidden, false)
  eq(#M.list_args("*.md"), 1)
end)

test("parse_last trusts only an absolute path and keeps newlines inside a name", function()
  eq(M.parse_last("/work/a.md\n"), "/work/a.md")
  eq(M.parse_last("/work/a\nb.md\n"), "/work/a\nb.md")
  eq(M.parse_last("relative/a.md\n"), nil)
  eq(M.parse_last(""), nil)
  eq(M.parse_last("\n"), nil)
  eq(M.parse_last(nil), nil)
  eq(M.parse_last("/work/a\0b.md\n"), nil)
end)

test("panel_bounds rejects NaN, which fails every range comparison", function()
  raises(function() M.configure({ panel_bounds = { 0 / 0, 0.1, 0.5, 0.5 } }) end, "panel_bounds")
  raises(function() M.configure({ panel_bounds = { 0.1, 0.1, 0.5, 0 / 0 } }) end, "panel_bounds")
end)


test("a very wide width is passed as plain digits, not as 1e+15, which glow rejects", function()
  local cfg = M.configure({ renderers = { "glow" }, width = 1e15, auto_reload = false })
  local r = M.resolve(cfg, probe_from(ALL), { file = FILE })
  eq(r.argv, { "/bin/glow", "-p", "-w", "1000000000000000", FILE })
end)

test("search_dirs adds no home-relative directories when HOME is empty", function()
  local dirs = M.search_dirs(M.configure(), "/usr/bin", "", { amber_prefix = "", xdg_data_home = "", prefix = "" })
  eq(dirs, { "/usr/bin", "/opt/homebrew/bin", "/usr/local/bin", "/bin" })
end)

test("empty bin, theme and glob are rejected instead of becoming a binary named '', a blank flag, or match-all", function()
  raises(function() M.configure({ bin = "" }) end, "bin")
  raises(function() M.configure({ theme = "" }) end, "theme")
  raises(function() M.configure({ glob = "" }) end, "glob")
end)

print(string.format("\n%d tests, %d failed", total, failures))
os.exit(failures == 0 and 0 or 1)
