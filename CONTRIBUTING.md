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

Nobody edits a version number. When a merge to `main` contains a fix or a feature and every workflow passes on that commit, [version.yml](.github/workflows/version.yml) tags the next version and starts [release.yml](.github/workflows/release.yml), which publishes the GitHub release. It also starts the Pixel UI build for the tag. `install.sh` picks up the new tag, so merge only what is ready to ship.

- A feature or a breaking change raises the minor number, and any other change that ships raises the patch. Merges with only docs, tests or CI commits release nothing. The commit subjects decide: see the [table](https://github.com/andrew-bierman/.github#versionyml).
- `M.version` in [lua/rex-markdown/init.lua](lua/rex-markdown/init.lua) reads `0.0.0` on branches, and the real number in the tag. A copy that reports `0.0.0` was installed from a branch.
- To choose the next number yourself, raise `start` in [version.json](.github/version.json) in a PR.
- Below 1.0, an Amber range such as `^0.4.0` picks up fixes in 0.4.x but not 0.5.0. After a minor release, raise the range in the README.
