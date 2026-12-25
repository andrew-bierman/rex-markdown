# Limitations and what is untested

- **Local only.** The actions refuse when run against another Rex server, because the file listing, the renderers and the state file all live on the server's machine.
- **One split per call.** Opening a second file leaves the first pane open. Close it yourself.
- **The picker does not list gitignored or hidden files** because it uses `rg --files`. Open those with `path=`.
- **`watchexec` watches the directories that existed when the file was opened.** Reopen the file after you point its symlink at another target and then edit that target, delete and recreate its directory, or repoint a symlinked parent directory.
- **Only regular files open.** Directories, pipes and sockets are refused. Any extension is accepted by `path=`. Files over 5 MB open with a warning; huge-file behaviour (render time, re-render cost) is UNTESTED.
- **The pane width is not known to the server.** In a session with no window attached, a terminal reports 80x24, so set `width` explicitly if a renderer wraps badly.
- **Mise shims can still fail in the pane.** A mise shim can be chosen and then fail inside the pane (`mise ERROR ... is not a valid shim`) when no version is active. Activate the tool (`mise use -g glow@3`) or add its install directory to `path_search`.
- **Graphics renderers are unproven here.** Rex's terminal answers kitty graphics queries, but whether your client paints the pixels is not something this project could check. `renderer=glow` is the escape hatch.
- **No auto-install** of missing renderers and no layout settings; the split is fixed.
- **Tested headlessly on Linux and macOS.** See [VERIFICATION.md](VERIFICATION.md) for the test matrix.
