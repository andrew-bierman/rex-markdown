# rex-markdown contributor checks

Run the portable checks from the repository root. The [CI workflow](.github/workflows/ci.yml) runs luacheck, both Lua suites and `scripts/e2e actions`. The [Release checks workflow](.github/workflows/release-checks.yml) holds the required jobs: the Lua 5.1 suite, shell syntax checks and all of `scripts/e2e`.

```sh
luacheck lua tests examples
lua5.1 tests/core_test.lua
luajit tests/core_test.lua
bash -n tests/check.sh
bash -n tests/rex/smoke.sh
bash tests/install.sh   # install.sh into a throwaway dir; needs only git
```

Run the Rex integration suite with Python 3.9+, a fixture-compatible Rex on PATH, ripgrep and jq. The suite passes with Rex 0.1.0-preview.25 (API 24) and 1.0.2-preview.1 (API 37). Preview.22 lacks the fixture's `--no-fs` server flag. Check `rex version` before running it. Put the pinned `glow` 3.0.0 and `watchexec` 2.8.0 binaries from [mise.toml](mise.toml) directly on PATH so the fixture can find them under its temporary home.

```sh
scratch="$HOME/.cache/rxm"
mkdir -p "$scratch"
TMPDIR="$scratch" bash tests/rex/smoke.sh   # script mode: rex do init.lua --action NAME
TMPDIR="$scratch" python3 -I tests/e2e_rex.py   # server mode: the plugin in the server's own init.lua
TMPDIR="$scratch" python3 -I tests/e2e_pixel.py   # server mode: renderer = "pixel" and "auto" with a stand-in viewer
TMPDIR="$scratch" scripts/e2e   # every suite, including Amber (needs the network)
```

On the rig, use a writable SSD-backed parent and confirm its mount with `findmnt --target "$scratch"`. Budget for the entire absolute socket pathname, including `/rex-test-XXXXXXXX/rex.sock`. Keep it at or below 103 bytes for macOS and Linux compatibility. The launcher uses the supplied `TMPDIR` directly and fails before invoking Rex if it cannot create the fixture directory there. Outside the rig, the launcher retains its historical default when `TMPDIR` is unset.

The launcher asserts a private socket, the disposable server PID, zero initial sessions and disabled Tailscale. It checks for zero remaining sessions, stops the server, confirms that the socket refuses connections and removes the fixture directory. Keep the real Rex config and service outside this check. For config loading, the smoke suite validates the plugin under the private fixture. The separate `tests/check.sh` writes a scratch config under the calling home and must be scoped to an isolated Rex when doing rig verification.

Report the tested revision, Rex and tool versions, exit status and skips. A passing run with skips leaves the skipped behavior pending. The picker cases substitute `rex.ui.pick` and verify the invoking-pane directory, selection, rendering, and cancellation preserving pane count and reopen state. Native picker evidence requires a separate isolated client/server run. See the [Rex Lua integration notes](docs/solutions/integration-issues/rex-lua-platform-gotchas-and-review-catches.md) for the action context required by real prompts.
