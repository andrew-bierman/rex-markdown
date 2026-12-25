# Verification

"Verified" below means observed in the headless `tests/rex/smoke.sh`, `tests/rex/minimal-path-e2e.sh` and `tests/e2e_rex.py` suites or the 68 tests in `tests/core_test.lua`. The macOS run used Rex preview.25 (API 24).

| Claim | Status | Evidence |
| --- | --- | --- |
| `setup{}` defaults, validation, argv building, renderer resolution, width and theme rules, file ordering, paste helpers | Verified | `tests/core_test.lua` (68 tests, pure Lua 5.1 and LuaJIT) |
| Module loads with `rex config check`, registers four actions, no warnings | Verified | smoke test |
| `md_open path=...` opens exactly one split, which runs the chosen renderer | Verified | smoke test, with a stub renderer and real `glow` |
| The invoking pane keeps focus; the split is horizontal at ratio 0.5 | Verified | smoke test, `rex session inspect` |
| Reload through `watchexec` after an append, a symlink target edit, or replace-by-rename | Verified | smoke test with the stub renderer, plus an append with real `glow` |
| A missing renderer, and a binary that is present but broken, are skipped and reported; the next renderer runs | Verified | smoke test |
| `renderer=NAME` forces one renderer; an unknown name, a missing file and an exhausted chain are errors that open nothing | Verified | smoke test |
| `md_reopen` reports "no previous file", then reopens the last file | Verified | smoke test |
| `md_pick` file listing, ordering and opening the choice | Verified, but with `rex.ui.pick` replaced by a stub that picks the first item | smoke test |
| The real picker UI in a Rex app (`rex.ui.pick`) | UNTESTED | `rex do` shows the question on every connected app, so it was not run against live apps |
| Actions registered in the server's own `init.lua`: argument schemas, pane, window and directory targeting, panels, zoomed panes, simultaneous pastes, prompts with no app connected | Verified on Linux with Rex 1.0.1 (API 31) | `tests/e2e_rex.py` |
| Refusal when the action runs against a remote host (`ctx.server`) | UNTESTED | Only the `is_remote` check is unit-tested; no remote host was available |
| Picker root comes from the invoking pane's working directory | Verified on macOS with Rex preview.25 (API 24) | Headless picker fixture selects and renders the file from that directory. Cancellation leaves the pane count and reopen state unchanged |
| `rdxt` as a renderer, including its reload | UNTESTED | Not installed here |
| `mddog` through rex-markdown: appearance and reload | UNTESTED | It stays running in a pane, but its output is image tiles; reload is read from its source only |
| `mdfried` through rex-markdown | UNTESTED | The adapter and `--watch` flag follow its `--help`; running it directly in a pane worked, through rex-markdown it was not run |
| `mdcat` and `bat` through rex-markdown | UNTESTED | Adapters follow `--help`; not run end-to-end when their mise shims have no active version |
| Kitty graphics painted by the Rex Linux client or the Mac app over tailscale | UNTESTED | The server's terminal accepts the protocol; no screenshot of a client was possible |
| Width in a visible pane, and `theme` values | UNTESTED | Flags follow `--help`; panes in the test session had no window attached |
| The keybinding examples | UNTESTED | |
