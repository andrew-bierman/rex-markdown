# Release handoff

Tags and GitHub releases are automatic: see [Releasing](../CONTRIBUTING.md#releasing). The steps below cover verification, install and recovery.

The confirmed distribution channel is the private GitHub repository and a Rex plugin checkout. Use the verified `main` commit as the release identifier. The [Release checks workflow](../.github/workflows/release-checks.yml) runs the portable fixtures. The run operator owns confirmation of any additional distribution channel.

1. The publisher opens the roadmap PR from the reviewable branch in the Go-live branch proof artifact. Give the run operator its URL, head SHA, review state and the `fixtures` job link. Confirm required checks and merge requirements against that exact head. Include the [contributor checks](../AGENTS.md) in review.
2. After merge, verify the resulting commit on `main` and record its SHA and successful Release checks link. Reconcile private smoke, pending launch blockers and any native picker gate against the merged revision. Add the canonical roadmap PR URL and launch bead IDs to the originating Gas City bead `rxmd-g7by`. [Roadmap](ROADMAP.md)
3. Use the operator-approved plugin checkout loaded by the active Rex config. In that checkout, proceed only if `git status --porcelain` succeeds and prints no entries. Run `git fetch origin main`, then `git switch --detach <merge-sha>` with the full merge SHA recorded in step 2. Stop if either command fails or if `git rev-parse HEAD` fails or reports a different SHA. Once `HEAD` matches, run `rex config check && rex config reload`. Verify with `rex actions | grep md_` that `md_open`, `md_pick` and `md_reopen` are present. Open a known Markdown file and confirm that its content appears in a split.
4. Record the completion evidence and any unresolved gate. The target is 8 AM Mountain Time. The run operator must confirm its calendar date.

If native picker evidence is required, use an isolated Rex client and server. Start in a pane whose directory differs from the session’s. Check that the picker lists the pane’s files, that selection renders the chosen file, and that cancellation preserves pane count and reopen state. Record client and server versions and fixture cleanup.
