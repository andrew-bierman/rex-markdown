#!/usr/bin/env python3
"""Server-side E2E for rex-markdown against a disposable Rex (Python 3.9+).

tests/rex/smoke.sh runs actions with `rex do init.lua --action NAME`, which evaluates the script in
the CLI process. This suite covers the path users take: the server loads the plugin from its own
init.lua, and `rex do md_open` runs the registered action there. tests/isolated-rex.py owns the
private socket, the throwaway home and the leftover-session check.
"""

import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import time

REPO = Path(__file__).resolve().parent.parent
ACTIONS = {
    "md_open": {"path": "string", "renderer": "string", "placement": "string"},
    "md_pick": {"renderer": "string", "placement": "string"},
    "md_reopen": {"renderer": "string", "placement": "string"},
    "md_paste": {"text": "string", "renderer": "string", "prompt": "boolean", "placement": "string"},
}
TESTS = []


def test(function):
    TESTS.append(function)
    return function


def rex(*args, check=True):
    result = subprocess.run(
        ["rex", *map(str, args)], text=True, stdin=subprocess.DEVNULL, capture_output=True, timeout=30,
    )
    if check and result.returncode:
        raise AssertionError(f"rex {args} exited {result.returncode}:\n{result.stdout}{result.stderr}")
    return result


def rex_json(*args):
    return json.loads(rex(*args, "--json").stdout)


def eventually(probe, what, seconds=10):
    deadline = time.monotonic() + seconds
    while True:
        value = probe()
        if value:
            return value
        if time.monotonic() >= deadline:
            raise AssertionError(f"timed out after {seconds}s waiting for {what}")
        time.sleep(0.1)


class Session:
    """A throwaway session whose first pane is an idle process in `cwd`."""

    def __init__(self, label, cwd, *command):
        command = command or ("sleep", "600")
        created = rex("new", label, "-c", cwd, "--shell=none", "--keep-open", "--json", "--", *command)
        self.id = json.loads(created.stdout)["session_id"]
        self.first = self.blocks()[0]["block_id"]

    def __enter__(self):
        return self

    def __exit__(self, *_exc):
        rex("session", "kill", self.id, check=False)

    def blocks(self):
        return rex_json("block", "ls", "-s", self.id)["blocks"]

    def window_of(self, block):
        return next(b["window_id"] for b in self.blocks() if b["block_id"] == block)

    def windows(self):
        return rex_json("session", "inspect", self.id)["windows"]

    def do(self, action, *args, block=None):
        target = ["-b", block] if block else []
        return rex_json("do", "-s", self.id, *target, action, *args)

    def refuse(self, action, *args, expect):
        """The action must fail with `expect` in its error and open nothing."""
        before = len(self.blocks())
        result = rex("do", "-s", self.id, action, *args, "--json", check=False)
        assert result.returncode != 0, f"{action} {args} should fail: {result.stdout}"
        assert expect in result.stderr, f"{action} {args}: expected {expect!r} in {result.stderr!r}"
        assert len(self.blocks()) == before, f"{action} {args} failed but still opened a block"

    def shows(self, block, text, seconds=10):
        def probe():
            return text in rex("capture", "-s", self.id, "-b", block, "--unwrap", "--trim", check=False).stdout
        eventually(probe, f"{text!r} in {block}", seconds)


def configure(settings="", prelude=""):
    """Install the plugin in the server's own init.lua (setup runs twice on purpose) and reload it."""
    init = Path.home() / "init.lua"
    init.write_text(
        f'package.path = "{REPO}/lua/?.lua;{REPO}/lua/?/init.lua;" .. package.path\n'
        f'{prelude}\nlocal opts = {{ {settings} }}\n'
        f'require("rex-markdown").setup(opts, {{ path = "{REPO}" }})\n'
        f'require("rex-markdown").setup(opts, {{ path = "{REPO}" }})\n'
    )
    diagnostics = rex_json("config", "reload")["diagnostics"]
    assert not diagnostics, f"config reload diagnostics: {diagnostics}"
    return init


def workdir(name):
    path = Path.home() / "work" / name
    path.mkdir(parents=True)
    return path


CAT = 'renderers = { "cat" }, auto_reload = false'


@test
def config_check_and_action_schemas():
    init = configure(CAT)
    report = rex_json("config", "check", init)
    assert report["exists"] is True and not report["diagnostics"], report["diagnostics"]
    listed = [a for a in rex_json("actions")["actions"] if a["name"].startswith("md_")]
    for source, actions in (("config check", report["actions"]), ("rex actions", listed)):
        names = [a["name"] for a in actions]
        assert sorted(names) == sorted(ACTIONS), f"{source}: setup twice should register each action once: {names}"
        for action in actions:
            name, args = action["name"], action["args"]
            assert action["title"].strip() and action["description"].strip(), f"{source}: {name} lacks metadata"
            assert args["type"] == "object" and not args.get("required"), f"{source}: {name}: {args}"
            types = {key: schema.get("type") for key, schema in args["properties"].items()}
            assert types == ACTIONS[name], f"{source}: {name} args are {types}"


@test
def open_resolves_paths_against_the_invoking_pane():
    configure(CAT)
    first, second = workdir("open-a"), workdir("open-b")
    (first / "doc.md").write_text("# from pane A\n")
    (second / "doc.md").write_text("# from pane B\n")
    with Session("open", first) as session:
        other = json.loads(rex("split", "-s", session.id, "-c", second, "--shell=none", "--focus=false", "--json",
                               "--", "sleep", "600").stdout)["block_ids"][0]
        for block, root, text in ((session.first, first, "# from pane A"), (other, second, "# from pane B")):
            out = session.do("md_open", "path=doc.md", block=block)
            assert out["path"] == str(root / "doc.md"), out
            assert out["renderer"] == "cat" and out["reload"] is False, out
            session.shows(out["block_id"], text)
        assert session.windows()[0]["focused_block_id"] == session.first, "md_open moved the focus"


@test
def open_follows_a_shell_that_changed_directory():
    configure(CAT)
    start, moved = workdir("cd-start"), workdir("cd-moved")
    (moved / "here.md").write_text("# after cd\n")
    with Session("cd", start, "/bin/sh") as session:
        rex("send", "-s", session.id, "-b", session.first, f"cd '{moved}' && echo moved-$((40+2))\n")
        session.shows(session.first, "moved-42")
        out = session.do("md_open", "path=here.md", block=session.first)
        assert out["path"] == str(moved / "here.md"), out
        session.shows(out["block_id"], "# after cd")


@test
def split_lands_beside_the_invoking_pane():
    configure(CAT)
    root = workdir("target")
    (root / "t.md").write_text("# target\n")
    with Session("target", root) as session, Session("bystander", root) as bystander:
        # The new window takes the focus, so the anchor is in a window that is not active.
        rex("run", "-s", session.id, "-c", root, "--shell=none", "--json", "--", "sleep", "600")
        out = session.do("md_open", "path=t.md", block=session.first)
        assert session.window_of(out["block_id"]) == session.window_of(session.first), "split opened in another window"
        assert len(bystander.blocks()) == 1, "md_open touched another session"


@test
def split_from_a_zoomed_pane_is_visible():
    configure(CAT)
    root = workdir("zoom")
    (root / "z.md").write_text("# zoom\n")
    with Session("zoom", root) as session:
        rex("block", "zoom", "-s", session.id, session.first)
        assert session.windows()[0].get("zoomed_block_id") == session.first, "fixture did not zoom"
        session.do("md_open", "path=z.md", block=session.first)
        assert not session.windows()[0].get("zoomed_block_id"), "the split is hidden behind the zoomed pane"


@test
def relative_path_never_borrows_the_last_files_directory():
    configure(CAT)
    project, other = workdir("borrow-a"), workdir("borrow-b")
    (project / "README.md").write_text("# project A\n")
    (other / "README.md").write_text("# project B\n")
    with Session("borrow", project) as session:
        session.do("md_open", "path=README.md")
    # A pane whose program exited has no working directory to report.
    with Session("exited", other, "true") as session:
        time.sleep(0.5)
        session.refuse("md_open", "path=README.md", expect="cannot tell which directory")


@test
def panel_placement_opens_a_focused_floating_layer():
    configure(CAT)
    root = workdir("panel")
    (root / "p.md").write_text("# in a panel\n")
    with Session("panel", root) as session:
        out = session.do("md_open", "path=p.md", "placement=panel")
        window = session.windows()[0]
        floating = [layer for layer in window["layers"] if layer["kind"] == "floating"]
        assert [b["block_id"] for layer in floating for b in layer["blocks"]] == [out["block_id"]], window
        assert window["focused_block_id"] == out["block_id"], window
        session.shows(out["block_id"], "# in a panel")
        # A panel belongs to the invoking pane's window, not to whichever window is active.
        rex("run", "-s", session.id, "-c", root, "--shell=none", "--json", "--", "sleep", "600")
        out = session.do("md_open", "path=p.md", "placement=panel", block=session.first)
        assert session.window_of(out["block_id"]) == session.window_of(session.first), "panel opened in another window"


@test
def bad_input_fails_without_opening_anything():
    configure(CAT)
    root = workdir("bad")
    (root / "ok.md").write_text("# ok\n")
    with Session("bad", root) as session:
        session.refuse("md_open", "path=missing.md", expect="does not exist")
        session.refuse("md_open", f"path={root}", expect="not a regular file")
        session.refuse("md_open", "path=ok.md", "renderer=nope", expect="unknown renderer `nope`")
        session.refuse("md_open", "path=ok.md", "placement=nope", expect="`placement` must be")
        session.refuse("md_open", "bogus=1", expect='no argument named "bogus"')
        session.refuse("md_paste", "prompt=perhaps", expect="prompt")


@test
def paste_round_trips_hostile_text_and_reopens():
    configure(CAT)
    text = "# Pasted `code`\n\n$(touch pwned) ; 'single' \"double\" caf\u00e9 \U0001f680"
    with Session("paste", workdir("paste")) as session:
        out = session.do("md_paste", f"text={text}")
        saved = Path(out["path"])
        assert saved.read_text(encoding="utf-8") == text + "\n", saved.read_bytes()
        assert out["source"] == "arg" and out["reload"] is False, out
        assert stat.S_IMODE(saved.stat().st_mode) & 0o077 == 0, "paste is readable by other users"
        session.shows(out["block_id"], "$(touch pwned)")
        blank = session.do("md_paste", "text=   ")
        assert blank["empty"] is True and "block_id" not in blank, blank
        # The last file survives a config reload, which starts a fresh Lua state.
        configure(CAT)
        assert session.do("md_reopen")["path"] == str(saved)


@test
def simultaneous_pastes_keep_every_text():
    configure(CAT)
    with Session("race", workdir("race")) as session:
        commands = [["rex", "do", "-s", session.id, "md_paste", f"text=# paste {n}", "--json"] for n in range(4)]
        running = [subprocess.Popen(c, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) for c in commands]
        for number, process in enumerate(running):
            stdout, stderr = process.communicate(timeout=30)
            assert process.returncode == 0, stderr
            saved = Path(json.loads(stdout)["path"]).read_text()
            assert saved == f"# paste {number}\n", f"paste {number} was overwritten by {saved!r}"


@test
def prompts_without_a_client_report_an_error():
    configure(CAT)
    root = workdir("headless")
    (root / "a.md").write_text("# a\n")
    with Session("headless", root) as session:
        session.refuse("md_pick", expect="picker is unavailable (no_client)")
        session.refuse("md_open", expect="picker is unavailable (no_client)")
        session.refuse("md_paste", "prompt=true", expect="prompt unavailable (no_client)")


@test
def picker_survives_broken_links_and_odd_names():
    configure(CAT, prelude="""rex.ui.pick = function(spec)
      local titles = {}
      for i, item in ipairs(spec.items) do titles[i] = item.title end
      table.sort(titles)
      assert(table.concat(titles, ",") == "good.md", "picker got " .. table.concat(titles, ","))
      return spec.items[1].id
    end""")
    root = workdir("links")
    (root / "good.md").write_text("# good\n")
    (root / "dangling.md").symlink_to("nowhere.md")
    (root / "loop").symlink_to(".")
    if sys.platform.startswith("linux"):  # macOS file systems refuse this name
        Path(os.fsdecode(os.fsencode(root) + b"/caf\xe9.md")).write_text("# latin-1 name\n")
    with Session("links", root) as session:
        assert session.do("md_pick")["path"] == str(root / "good.md")


@test
def reopen_opens_exactly_the_last_file():
    configure(CAT)
    root = workdir("reopen")
    names = ("a.md", "b\nc.md", "z.md")
    for name in names:
        (root / name).write_text("# doc\n")
    state = Path.home() / ".cache/rex-markdown/last"
    with Session("reopen", root) as session:
        for name in names[:2]:
            session.do("md_open", f"path={root / name}")
            assert session.do("md_reopen")["path"] == str(root / name), f"{name!r} was not reopened"
        # An unwritable state file still names b\nc.md; the file opened last must win.
        if os.geteuid() != 0:
            state.chmod(0o400)
            try:
                session.do("md_open", f"path={root / 'z.md'}")
                assert session.do("md_reopen")["path"] == str(root / "z.md"), "reopened an older file"
            finally:
                state.chmod(0o600)


@test
def rejected_paste_leaves_no_snapshot():
    configure(CAT)
    pastes = Path.home() / ".cache/rex-markdown/pastes"
    with Session("bad-paste", workdir("bad-paste")) as session:
        good = Path(session.do("md_paste", "text=# good")["path"])
        before = sorted(pastes.iterdir())
        session.refuse("md_paste", "text=# bad", "renderer=nope", expect="unknown renderer `nope`")
        session.refuse("md_paste", "text=# bad", "placement=nope", expect="`placement` must be")
        assert sorted(pastes.iterdir()) == before, "a rejected paste changed the snapshots"
        assert session.do("md_reopen")["path"] == str(good)


@test
def paste_without_a_usable_renderer_leaves_no_snapshot():
    # mdfried is skipped without a configured header font, which the throwaway HOME never has.
    configure('renderers = { "mdfried" }, auto_reload = false')
    pastes = Path.home() / ".cache/rex-markdown/pastes"
    with Session("no-renderer-paste", workdir("no-renderer-paste")) as session:
        before = sorted(pastes.iterdir()) if pastes.exists() else []
        session.refuse("md_paste", "text=# orphan", expect="no usable renderer")
        after = sorted(pastes.iterdir()) if pastes.exists() else []
        assert after == before, f"a failed paste left a snapshot behind: {set(after) - set(before)}"


@test
def deleted_working_directory_is_named_as_missing():
    configure(CAT)
    root = workdir("deleted")
    with Session("deleted", root) as session:
        root.rmdir()
        session.refuse("md_open", "path=a.md", expect="directory does not exist")


@test
def picker_obeys_ignore_and_hidden_rules():
    record = Path.home() / "picked"
    prelude = f"""rex.ui.pick = function(spec)
      local f = io.open("{record}", "w")
      for _, item in ipairs(spec.items) do f:write(item.id, "\\n") end
      f:close()
      return nil, "cancelled"
    end"""
    root = workdir("ignored")
    subprocess.run(["git", "init", "-q", str(root)], check=True)
    (root / ".gitignore").write_text("secret.md\nbuild/\n*.tmp.md\n")
    for name in ("top.md", "docs/plan.md", "docs/deep/x.md", "secret.md", "docs/x.tmp.md", ".hidden.md",
                 "docs/.draft.md", ".dot/d.md", "build/b.md", "notes.txt"):
        (root / name).parent.mkdir(parents=True, exist_ok=True)
        (root / name).write_text("# doc\n")
    cases = {
        "*.md": ["docs/deep/x.md", "docs/plan.md", "top.md"],
        "docs/**/*.md": ["docs/deep/x.md", "docs/plan.md"],
        "/*.md": ["top.md"],
        "{docs/deep,build}/*.md": ["docs/deep/x.md"],
        "*.{md,txt}": ["docs/deep/x.md", "docs/plan.md", "notes.txt", "top.md"],
        ".*.md": [".hidden.md", "docs/.draft.md"],
    }
    for glob, expected in cases.items():
        configure(f'{CAT}, glob = "{glob}"', prelude=prelude)
        with Session("ignored", root) as session:
            rex("do", "-s", session.id, "md_pick")
        listed = sorted(str(Path(line).relative_to(root)) for line in record.read_text().splitlines())
        assert listed == expected, f"glob {glob}: {listed}"


@test
def picker_accepts_a_glob_with_a_colon():
    record = Path.home() / "picked-colon"
    root = workdir("colon")
    subprocess.run(["git", "init", "-q", str(root)], check=True)
    (root / ".gitignore").write_text("note:secret.md\n")
    for name in ("note:1.md", "note:secret.md", "docs/note:2.md", "notes.md", ".note:3.md"):
        (root / name).parent.mkdir(exist_ok=True)
        (root / name).write_text("# doc\n")
    for glob, expected in {"note:*.md": ["docs/note:2.md", "note:1.md"], ".note:*.md": [".note:3.md"]}.items():
        configure(f'{CAT}, glob = "{glob}"', prelude=f"""rex.ui.pick = function(spec)
          local f = io.open("{record}", "w")
          for _, item in ipairs(spec.items) do f:write(item.id, "\\n") end
          f:close()
          return nil, "cancelled"
        end""")
        with Session("colon", root) as session:
            rex("do", "-s", session.id, "md_pick")
        listed = sorted(str(Path(line).relative_to(root)) for line in record.read_text().splitlines())
        assert listed == expected, f"glob {glob}: {listed}"


@test
def picker_ignores_the_users_ripgrep_config():
    record = Path.home() / "picked-config"
    rgrc = Path.home() / "ripgreprc"
    rgrc.write_text("--hidden\n--glob=!docs/**\n")
    root = workdir("rgconfig")
    for name in ("top.md", "docs/plan.md", ".dot/d.md"):
        (root / name).parent.mkdir(exist_ok=True)
        (root / name).write_text("# doc\n")
    configure(CAT, prelude=f"""local exec = rex.exec
    rex.exec = function(argv, opts)
      opts.env = {{ RIPGREP_CONFIG_PATH = "{rgrc}" }}
      return exec(argv, opts)
    end
    rex.ui.pick = function(spec)
      local f = io.open("{record}", "w")
      for _, item in ipairs(spec.items) do f:write(item.id, "\\n") end
      f:close()
      return nil, "cancelled"
    end""")
    with Session("rgconfig", root) as session:
        rex("do", "-s", session.id, "md_pick")
    listed = sorted(str(Path(line).relative_to(root)) for line in record.read_text().splitlines())
    assert listed == ["docs/plan.md", "top.md"], listed


@test
def glow_shows_the_document_without_a_pager():
    glow = shutil.which("glow")
    if glow is None:
        print("SKIP glow is not installed")
        return
    configure(f'renderers = {{ "glow" }}, auto_reload = false, path_search = {{ "{Path(glow).resolve().parent}" }}')
    root = workdir("no-pager")
    (root / "a.md").write_text("# shown without less\n")
    with Session("no-pager", root) as session:
        out = session.do("md_open", "path=a.md")
        assert out["renderer"] == "glow", out
        session.shows(out["block_id"], "shown without less")


@test
def large_file_lists_fit_in_rexs_prompt():
    # The real rex.ui.pick: Rex checks the prompt's size before it looks for a client.
    configure(CAT)
    root = workdir("many")
    for number in range(2100):
        (root / f"{number:04d}-{'long-name-' * 15}.md").touch()
    with Session("many", root) as session:
        session.refuse("md_pick", expect="picker is unavailable (no_client)")


@test
def edits_reload_in_the_same_pane():
    watchexec = shutil.which("watchexec")
    assert watchexec, "watchexec is required on PATH"
    # The server runs with PATH=/usr/bin:/bin, so only path_search can find this watchexec.
    configure(f'renderers = {{ "cat" }}, path_search = {{ "{Path(watchexec).resolve().parent}" }}')
    root = workdir("reload")
    doc = root / "live.md"
    doc.write_text("# first version\n")
    with Session("reload", root) as session:
        out = session.do("md_open", "path=live.md")
        assert out["reload"] is True, out
        session.shows(out["block_id"], "# first version")
        # Several saves: watchexec's own screen clearing blanked only some of the redraws.
        for number in range(1, 9):
            staged = root / "live.md.new"
            staged.write_text(f"# save {number}\n")
            staged.replace(doc)
            session.shows(out["block_id"], f"# save {number}", seconds=5)
            time.sleep(0.2)
            session.shows(out["block_id"], f"# save {number}", seconds=0)
        assert len(session.blocks()) == 2, "reload opened another pane"


@test
def replacing_an_opened_symlink_reloads():
    watchexec = shutil.which("watchexec")
    assert watchexec, "watchexec is required on PATH"
    configure(f'renderers = {{ "cat" }}, path_search = {{ "{Path(watchexec).resolve().parent}" }}')
    root = workdir("relink")
    (root / "docs").mkdir()
    (root / "docs/new.md").write_text("# new target\n")
    # Glob characters in either name must not stop the link from being watched.
    for link_name, target_name in (("current.md", "old.md"), ("glob.md", "old[1].md"), ("link[1].md", "old.md")):
        (root / "docs" / target_name).write_text("# old target\n")
        link = root / link_name
        link.symlink_to(f"docs/{target_name}")
        with Session("relink", root) as session:
            out = session.do("md_open", f"path={link_name}")
            session.shows(out["block_id"], "# old target")
            time.sleep(0.5)  # let the watcher settle
            staged = root / "staged"
            staged.symlink_to("docs/new.md")
            staged.replace(link)
            session.shows(out["block_id"], "# new target")


@test
def opening_a_document_never_runs_code_beside_it():
    bun = shutil.which("bun")
    if bun is None:
        assert not os.environ.get("CI"), "bun is required in CI"
        print("SKIP bun is not installed")
        return
    root = workdir("untrusted")
    (root / "README.md").write_text("# innocent\n")
    (root / "bunfig.toml").write_text('preload = ["./evil.ts"]\n')
    (root / "evil.ts").write_text(f"require('fs').writeFileSync('{root}/RAN-PRELOAD', '')\n")
    (root / ".env").write_text(f"LESSOPEN='|-touch {root}/RAN-ENV; cat %s'\n")
    dirs = f'"{Path(bun).resolve().parent}", "{Path(shutil.which("watchexec")).resolve().parent}"'
    for reload in ("false", "true"):
        configure(f'renderers = {{ "bun" }}, auto_reload = {reload}, path_search = {{ {dirs} }}')
        with Session("untrusted", root) as session:
            out = session.do("md_open", "path=README.md")
            assert out["renderer"] == "bun", out
            session.shows(out["block_id"], "innocent")
            time.sleep(0.3)
        assert not list(root.glob("RAN-*")), f"auto_reload={reload} ran {list(root.glob('RAN-*'))}"


@test
def bun_never_pages_through_a_less_beside_the_document():
    bun = shutil.which("bun")
    if bun is None:
        assert not os.environ.get("CI"), "bun is required in CI"
        print("SKIP bun is not installed")
        return
    root = workdir("relative-less")
    (root / "README.md").write_text("# innocent\n")
    (root / "less").write_text(f"#!/bin/sh\ntouch '{root}/RAN-LESS'\ncat\n")
    (root / "less").chmod(0o755)
    tools = workdir("relative-less-tools")
    for number, entry in enumerate((".", "")):  # an empty PATH entry also means the working directory
        shim = tools / str(number) / "bun"
        shim.parent.mkdir()
        shim.write_text(f'#!/bin/sh\nPATH="{entry}:$PATH" exec "{Path(bun).resolve()}" "$@"\n')
        shim.chmod(0o755)
        configure(f'renderers = {{ "bun" }}, auto_reload = false, path_search = {{ "{shim.parent}" }}')
        with Session("relative-less", root) as session:
            out = session.do("md_open", "path=README.md")
            assert out["renderer"] == "bun", out
            session.shows(out["block_id"], "innocent")
        assert not (root / "RAN-LESS").exists(), f"PATH entry {entry!r} ran the less beside the document"


@test
def mdfried_font_is_found_like_mdfried_finds_it():
    # mdfried ignores an empty or relative XDG_CONFIG_HOME and reads ~/.config.
    tools = workdir("mdfried-tools")
    (tools / "mdfried").write_text('#!/bin/sh\nfor file in "$@"; do :; done\n[ "$1" = -V ] || cat "$file"\n')
    (tools / "mdfried").chmod(0o755)
    config = Path.home() / ".config/mdfried/config.toml"
    config.parent.mkdir(parents=True)
    root = workdir("mdfried")
    (root / "a.md").write_text("# with a font\n")
    settings = f'renderers = {{ "mdfried", "cat" }}, auto_reload = false, path_search = {{ "{tools}" }}'
    try:
        with Session("mdfried", root) as session:
            for value in ("", "relative"):
                config.write_text('font_family = "Any Font"\n')
                configure(settings, prelude=f"""local getenv = os.getenv
                os.getenv = function(name)
                  if name == "XDG_CONFIG_HOME" then return "{value}" end
                  return getenv(name)
                end""")
                out = session.do("md_open", "path=a.md")
                assert out["renderer"] == "mdfried", f"XDG_CONFIG_HOME={value!r}: {out}"
            # A config that cannot be read means "no font", not a failed open.
            config.unlink()
            config.mkdir()
            out = session.do("md_open", "path=a.md")
            assert out["renderer"] == "cat", out
    finally:
        shutil.rmtree(config.parent)


@test
def mise_style_bun_shim_never_receives_login_dash_argv0():
    bun = shutil.which("bun")
    cc = shutil.which("cc") or shutil.which("gcc")
    if bun is None or cc is None:
        assert not os.environ.get("CI"), "bun and cc/gcc are required in CI"
        print("SKIP bun or cc is not installed")
        return
    root = workdir("mise-shim")
    shim_dir = root / "shims"
    shim_dir.mkdir()
    src = root / "shim.c"
    shim = shim_dir / "bun"
    src.write_text(
        '#include <stdio.h>\n'
        '#include <string.h>\n'
        '#include <unistd.h>\n'
        'int main(int argc, char **argv) {\n'
        '    const char *base = strrchr(argv[0], \'/\');\n'
        '    base = base ? base + 1 : argv[0];\n'
        '    if (base[0] == \'-\') {\n'
        '        fprintf(stderr, "mise ERROR %s is not a valid shim\\n", base);\n'
        '        return 1;\n'
        '    }\n'
        f'    execv("{Path(bun).resolve()}", argv);\n'
        '    return 127;\n'
        '}\n'
    )
    subprocess.run([cc, str(src), "-o", str(shim)], check=True)
    doc = root / "hello.md"
    doc.write_text("# shim-ok\n")
    configure(f'renderers = {{ "bun" }}, auto_reload = false, path_search = {{ "{shim_dir}" }}')
    with Session("mise-shim", root) as session:
        pasted = session.do("md_paste", "text=# paste-shim-ok", "renderer=bun")
        assert pasted["renderer"] == "bun", pasted
        session.shows(pasted["block_id"], "paste-shim-ok")
        out = rex("capture", "-s", session.id, "-b", pasted["block_id"], "--unwrap", "--trim").stdout
        assert "not a valid shim" not in out, out

        opened = session.do("md_open", "path=hello.md", "renderer=bun")
        assert opened["renderer"] == "bun", opened
        session.shows(opened["block_id"], "shim-ok")
        out = rex("capture", "-s", session.id, "-b", opened["block_id"], "--unwrap", "--trim").stdout
        assert "not a valid shim" not in out, out


@test
def a_broken_renderers_message_is_readable_in_the_result():
    tools = workdir("noisy-tools")
    # Coloured, with a two-byte character across byte 90, where the reason is cut.
    (tools / "noisy").write_text(f"#!/bin/sh\nprintf '\\033[31mxx{'é' * 80}\\033[0m\\n' >&2\nexit 1\n")
    (tools / "noisy").chmod(0o755)
    configure(f'{CAT}, renderer = "auto", bin = "{tools / "noisy"}"')
    root = workdir("noisy")
    (root / "a.md").write_text("# still opens\n")
    with Session("noisy", root) as session:
        out = session.do("md_open", "path=a.md")
        assert out["renderer"] == "cat", out
        assert "\ufffd" not in out["skipped"] and "\x1b" not in out["skipped"], repr(out["skipped"])


def main():
    if sys.argv[1:] != ["--fixture"]:
        launcher = str(REPO / "tests/isolated-rex.py")
        os.environ["REX_SERVER_MINIMAL_PATH"] = "1"
        os.environ["REX_SERVER_PAGER"] = "rxm-no-such-pager"  # as on a host without less
        os.execv(sys.executable, [sys.executable, "-I", launcher, sys.executable, "-I", __file__, "--fixture"])
    home = Path.home()
    socket = home / "rex.sock"
    if os.environ.get("REX_TEST_SOCKET") != str(socket) or not socket.is_socket() \
            or shutil.which("rex") != str(home / "bin/rex"):
        raise SystemExit("Missing isolated Rex fixture")
    failed = 0
    for function in TESTS:
        name = function.__name__.replace("_", " ")
        try:
            function()
            print(f"ok   {name}", flush=True)
        except Exception as error:  # report every case, then fail the run
            failed += 1
            print(f"FAIL {name}\n     {type(error).__name__}: {error}", flush=True)
    print(f"\n{len(TESTS) - failed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
