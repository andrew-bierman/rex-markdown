#!/usr/bin/env python3
"""E2E for `renderer = "pixel"` and `"auto"` against a disposable Rex (Python 3.9+).

The viewer needs an Electron runtime and a display, so a stand-in for `rex-markdown-pixel` prints the
arguments it was started with. That argv is the contract between lua/rex-markdown/init.lua and
packages/rex-markdown-pixel/src/cli.ts, whose own tests cover the other side.
"""

import os
from pathlib import Path
import shutil
import sys

# `python3 -I` leaves the script's directory off the path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.dont_write_bytecode = True

from e2e_rex import CAT, REPO, Session, configure, workdir  # noqa: E402

NO_RUNTIME = "Could not locate @zenbu-labs/pixel runtime. Run `rex-markdown-pixel setup`"
TESTS = []


def test(function):
    TESTS.append(function)
    return function


def stand_in(directory, runtime=True):
    """Write a `rex-markdown-pixel` that answers the probe and otherwise prints its arguments.

    Without `runtime` it fails like the real one before `setup`: only when `--require-runtime` is passed.
    """
    missing = "" if runtime else f"echo 'rex-markdown-pixel: {NO_RUNTIME}' >&2; exit 1"
    binary = directory / "rex-markdown-pixel"
    binary.write_text(
        "#!/bin/sh\n"
        f'case " $* " in *" --require-runtime "*) {missing or ":"} ;; esac\n'
        'if [ "$1" = --version ]; then echo "rex-markdown-pixel 0.0.0"; exit 0; fi\n'
        'echo "FAKE-PIXEL argc=$#"\n'
        "printf '<%s>\\n' \"$@\"\n"
    )
    binary.chmod(0o755)
    return binary


def started_with(*argv):
    """What the stand-in prints for exactly `argv`: one argument a line, so a wrapped pane cannot blur them."""
    return "\n".join([f"FAKE-PIXEL argc={len(argv)}", *(f"<{arg}>" for arg in argv)])


def floating_blocks(session):
    layers = session.windows()[0]["layers"]
    return [b["block_id"] for layer in layers if layer["kind"] == "floating" for b in layer["blocks"]]


def document(name):
    root = workdir(name)
    doc = root / "doc.md"
    doc.write_text("# doc\n")
    return root, doc


@test
def pixel_opens_the_viewer_in_a_focused_panel():
    configure(f'renderer = "pixel", bin = "{stand_in(workdir("panel-bin"))}"')
    root, doc = document("panel")
    with Session("pixel-panel", root) as session:
        out = session.do("md_open", "path=doc.md")
        assert out["renderer"] == "pixel" and out["reload"] is True, out
        assert out["path"] == str(doc) and "skipped" not in out, out
        assert floating_blocks(session) == [out["block_id"]], session.windows()
        assert session.windows()[0]["focused_block_id"] == out["block_id"], session.windows()
        session.shows(out["block_id"], started_with("open", doc, "--transparent"))


@test
def settings_reach_the_viewers_command_line():
    configure(f'renderer = "pixel", bin = "{stand_in(workdir("settings-bin"))}", '
              'transparent = false, auto_reload = false, theme = "nord"')
    root, doc = document("settings")
    with Session("pixel-settings", root) as session:
        out = session.do("md_open", "path=doc.md")
        assert out["renderer"] == "pixel" and out["reload"] is False, out
        session.shows(out["block_id"], started_with("open", doc, "--no-watch", "--theme", "nord"))


@test
def viewer_is_found_by_name_in_path_search():
    tools = workdir("search-bin")
    stand_in(tools)
    configure(f'renderer = "pixel", path_search = {{ "{tools}" }}')
    root, doc = document("search")
    with Session("pixel-search", root) as session:
        out = session.do("md_open", "path=doc.md")
        assert out["renderer"] == "pixel", out
        session.shows(out["block_id"], started_with("open", doc, "--transparent"))


@test
def auto_uses_the_text_chain_until_the_runtime_is_installed():
    tools = workdir("auto-bin")
    configure(f'{CAT}, renderer = "auto", bin = "{stand_in(tools, runtime=False)}"')
    root, doc = document("auto")
    with Session("pixel-auto", root) as session:
        out = session.do("md_open", "path=doc.md")
        assert out["renderer"] == "cat", out
        for part in ("pixel (", "does not run", "Could not locate @zenbu-labs/pixel runtime"):
            assert part in out["skipped"], f"expected {part!r} in {out['skipped']!r}"
        assert floating_blocks(session) == [], "the text fallback opened in a panel"
        session.shows(out["block_id"], "# doc")
        # `rex-markdown-pixel setup` takes effect on the next open, without a config reload.
        stand_in(tools)
        out = session.do("md_open", "path=doc.md", block=session.first)
        assert out["renderer"] == "pixel" and "skipped" not in out, out
        session.shows(out["block_id"], started_with("open", doc, "--transparent", "--no-watch"))


@test
def asking_for_pixel_without_the_viewer_opens_nothing():
    # A name no host has installed; the default one could be in /usr/local/bin.
    configure(f'{CAT}, bin = "rxm-no-such-viewer"')
    root, _doc = document("absent")
    with Session("pixel-absent", root) as session:
        session.refuse("md_open", "path=doc.md", "renderer=pixel", expect="no usable renderer")


@test
def split_placement_keeps_the_viewer_out_of_a_panel():
    configure(f'renderer = "pixel", bin = "{stand_in(workdir("split-bin"))}"')
    root, doc = document("split")
    with Session("pixel-split", root) as session:
        out = session.do("md_open", "path=doc.md", "placement=split")
        assert out["renderer"] == "pixel", out
        assert floating_blocks(session) == [], session.windows()
        assert session.windows()[0]["focused_block_id"] == session.first, "the split took the focus"
        session.shows(out["block_id"], started_with("open", doc, "--transparent"))


@test
def pasted_text_is_opened_without_a_watcher():
    # auto_reload stays on in the settings: a paste is a snapshot, so md_paste turns it off by itself.
    configure(f'bin = "{stand_in(workdir("paste-bin"))}"')
    with Session("pixel-paste", workdir("pixel-paste")) as session:
        out = session.do("md_paste", "text=# pasted", "renderer=pixel")
        assert out["renderer"] == "pixel" and out["reload"] is False, out
        assert Path(out["path"]).read_text() == "# pasted\n", out
        session.shows(out["block_id"], started_with("open", out["path"], "--transparent", "--no-watch"))


def main():
    if sys.argv[1:] != ["--fixture"]:
        launcher = str(REPO / "tests/isolated-rex.py")
        os.environ["REX_SERVER_MINIMAL_PATH"] = "1"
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
