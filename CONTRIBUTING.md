# Development

```sh
mise install     # pinned watchexec and glow, used by the smoke test
mise run test    # pure-Lua unit tests (needs system lua5.1 or LuaJIT)
mise run check   # rex config check on a scratch init that loads this checkout
mise run test-install  # install.sh into a throwaway dir (needs only git)
mise run smoke   # Rex smoke tests in a throwaway session "rex-markdown-test"
```

The isolated smoke command is `bash tests/rex/smoke.sh` with Rex, Python 3.9+, ripgrep and jq on PATH. For SSD-backed scratch, create a short writable directory and set `TMPDIR` to it before running the smoke command. See [contributor checks](AGENTS.md) for the socket path budget. It uses a private Unix socket and temporary home. It verifies fixture session cleanup and checks that the socket refuses connections after shutdown. Watcher and real-renderer checks report skips if their tools are unavailable. CI runs the portable Lua suite. Planning notes from the first build are in [docs/history/](docs/history/).

Rex docs this uses:
- [Custom Actions](https://www.superlogical.com/rex/docs/customize/actions)
- [Custom UI](https://www.superlogical.com/rex/docs/customize/custom-ui)
- [Lua API](https://www.superlogical.com/rex/docs/reference/lua)
- [Configuration File](https://www.superlogical.com/rex/docs/customize/config)

# Releasing

Bump `M.version` in [lua/rex-markdown/init.lua](lua/rex-markdown/init.lua) in a PR. After it merges and every workflow passes on `main`, the `release` job tags that commit `vX.Y.Z` and publishes a GitHub release with generated notes. It also starts the Pixel UI build for the tag. `install.sh` and Amber version ranges pick up the new tag, so merge a bump only when `main` is ready to ship.
