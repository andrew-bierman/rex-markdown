# rex-markdown go-live roadmap

**Evidence date:** 2026-12-07 UTC. **Target:** 8 AM Mountain Time, calendar date pending confirmation by the run operator. **Go-live:** pending.

The branch is based on refreshed `origin/main` at [`1d93cc1`](https://github.com/andrew-bierman/rex-markdown/commit/1d93cc157da8e23438dc7584b1852994d91074a8), which includes [PR #2](https://github.com/andrew-bierman/rex-markdown/pull/2). The baseline [Release checks fixtures job](https://github.com/andrew-bierman/rex-markdown/actions/runs/47563228259/job/145809058259) passed. The PR disposition refresh at 03:10 UTC found zero [open PRs](https://github.com/andrew-bierman/rex-markdown/pulls?q=is%3Apr+is%3Aopen). Gas City evidence for originating bead `rxmd-g7by` lives in the go-live inventory, PR dispositions, launch queue and branch proof artifacts. The 2026-12-07 02:53–02:55 UTC inventory found zero open issues and zero open milestones. [Open issues](https://github.com/andrew-bierman/rex-markdown/issues?q=is%3Aissue+is%3Aopen) · [Open milestones](https://github.com/andrew-bierman/rex-markdown/milestones?state=open)

## Shipped capabilities

| Capability | Evidence |
| --- | --- |
| Open an explicit Markdown file in a horizontal split and reopen the last file across config reloads. | [Usage and verification](../README.md#quick-start) · [Action implementation](../lua/rex-markdown/init.lua) |
| Choose from a renderer chain, report skips and use an explicit renderer. Reload is available when the renderer supports it or pinned watchexec is available. | [Renderer guide](../README.md) · [Lua fixtures](../tests/core_test.lua) |
| List Markdown under the invoking pane’s directory and open the choice. Fixture cancellation preserves pane count and reopen state. | [Merged picker fixture](https://github.com/andrew-bierman/rex-markdown/pull/2) · [Smoke tests](../tests/rex/smoke.sh) |

## Ranked launch blockers

| Rank | Owner and dependency | Evidence needed to clear |
| --- | --- | --- |
| 1. Mise renderer shim can pass its probe then fail in the pane. | `rxmd-q5a1` integrates the correction from completed `rxmd-7jw`. | Green PR checks and isolated proof using a real shim on current main. [Known limitation](../README.md#limitations-and-what-is-untested) |
| 2. A symlinked Markdown file can stay stale when its target is edited elsewhere. | `rxmd-jcfc`. Reuse the short SSD fixture in `rxmd-87h9` for verification. | A same-pane refresh with watchexec 2.8.0 after an edit through the target, plus an ordinary atomic-save control and successful teardown. [Watcher code](../lua/rex-markdown/init.lua) |
| 3. Roadmap and release evidence need to land. | `rxmd-87h9` owns the branch and proof. The publisher and run operator own the PR and merged-revision evidence. | Reviewable commit, branch CI, merge SHA, and a comment on `rxmd-g7by`. [Release handoff](RELEASING.md) |
| 4. Missing or renamed documents can leave a stale preview. | Existing `rxmd-rii` owns this scope, with cases in `rxmd-jfx` and `rxmd-sqp`. | Isolated missing and renamed document proof from the existing work. |
| 5. Real client picker behavior needs a gate decision. | The run operator decides whether this gates launch and owns the isolated run if required. | Record client/server versions, invoking pane directory, selection, cancellation and cleanup. [Picker fixture evidence](https://github.com/andrew-bierman/rex-markdown/pull/2) |

The queue found two defensible new product blockers, `rxmd-q5a1` and `rxmd-jcfc`. The approved three-to-six new bead target remains pending.

## Verification, docs and release

| Area | Status and next action |
| --- | --- |
| Portable checks | Lua 5.1 and LuaJIT passed 36 cases each. Both shell scripts passed syntax checks. Publisher checks the PR head’s `fixtures` job, then the run operator records the merged-revision result. |
| Private smoke | 24 checks passed without skips on Linux with Rex preview.25 (API 24) and 1.0.2-preview.1 (API 37), glow 3.0.0 and watchexec 2.8.0. Both private servers shut down and their scratch parents were empty. See the [contributor commands](../AGENTS.md). |
| Native picker | Pending a gate decision and isolated client evidence. PR #2’s substituted picker covers the action logic. |
| Documentation | [Install instructions](../README.md#install), [contributor checks](../AGENTS.md) and [release handoff](RELEASING.md) are ready for branch review. |
| Release | The confirmed channel is cloning the private GitHub repo and validating the operator’s Rex config. The [releases](https://github.com/andrew-bierman/rex-markdown/releases) and [tags](https://github.com/andrew-bierman/rex-markdown/tags) inventories were empty. The run operator confirms the launch date and any additional channel before recording go-live. |
