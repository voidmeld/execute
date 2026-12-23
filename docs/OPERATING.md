# Operating guide

Manual loop for any project. Repositories scaffolded with the [product kit](api/product-kit.md#product-kit) run this via [solo mode](api/product-kit.md#solo-mode-in-a-product).

<a name="work-one-backlog-item"></a>

## Work on one backlog item

1. Read `AGENTS.md` and `BACKLOG.md`; pick the first ready request and define how to verify it.
2. Make the smallest change (or assign an independent slice via [helper brief](helper-brief.md) in its own worktree).
3. Test as a user would (live UI/CLI/parser behavior, exit codes, error messages).
4. Review the diff, update the backlog, commit, and run the fast check on the clean commit; fix and recheck before pushing.
5. Push via the approved route; if `main` moved, rebase/merge and rerun the fast check first.

For releases, run the release command from checked `main` under release authority and verify at the destination; check what arrived before retrying after an interruption.

<a name="grants"></a>

## Grants are optional

Never require computer-use or app-control grants; provide a grant-free path and put human-only steps on the owner's list.

## Stall check

Compare progress against the last checkpoint (`git log -1 --format='%h %cr %s' main`, `HEAD`, `git status --short --branch`). Wait if progressing, narrow the step if stuck, or record blockers and move to the next ready item. For stalled macOS jobs, capture `lsof -nP -p PID` and `ps -o pid=,ppid=,stat=,wchan=,etime=,rss=,%cpu= -p PID` (inspect pipes/FIFOs across samples).

## Library pull requests

One PR per change using Execute's [PR template](https://github.com/voidmeld/execute/blob/main/.github/pull_request_template.md); review and merge/close in the same tick once Gate passes; rebase stale branches; delete merged/closed branches; adopters repin per batch.
