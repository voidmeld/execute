# Operator reference

## Operator brief

The optional `tools/lib/lane-reports.luau` module lists every unacknowledged report in sorted order with
`unread(store)`. Supply lane names, report and marker readers, a marker writer and a content digest.
`acknowledge(store, lane)` records the digest and returns the exact report to display. Revised reports
appear again. Without the tool, list the nonempty reports, compare each digest with the saved digest
for that lane, and record the digest of the version you reviewed in the lane state directory.

An operator that reads procedures and a handoff note follows them poorly and trusts stale lines. `operator-brief`
derives the next move from live state instead, so the product's one command replaces both.

`compose(sources, idle, limit)` returns the text. Each source has a name and a `read` function that returns items
`{ text, move?, broken? }`. `Next` is the first broken item's move in source order, then the first other move, then
`idle`. Order sources by urgency. `Broken` lists every broken item before the sections, and each section shows at
most `limit` items. An item with `kind` and `lane` collapses with the others of its kind and broken state into one line
naming their lanes, so a long run of alike rows costs one line. A source that fails becomes a broken item, so a missing fact never reads as a healthy one.

`branches(lanes, host)` finds lane branches ahead of the trunk, the branch each one is stacked on, whether that
parent has `moved`, and how many of its commits already `landed` under another id. `lanes(lanes, host, branches)`
lists working, quiet, capped, reported and unowned lanes. A lane has reported when its report is newer than its work, and is quiet when its worktree, commits and optional
`evidence` path have not changed for `quietAfter` seconds. `landings(lanes, host, branches)` lists pending and running
landings, a running one whose process is gone, and the latest failure of each remaining branch.
It lists a lane stacked on another lane's branch, even when that parent has not moved, with the restack move.

The product configures the state directory, marker directory, branch prefix, trunk and the text of each move, where
`{lane}` and `{worker}` are replaced; a brief names its worker with a `helper: <name>` line. The host supplies `run`, `now`, `modified`, `created` and `identity`. The module only reads.

## Operator process

The [six-point process](../quality-loop.md#process) depends on a few facts an operator forgets under load.
`operator-process` returns each one as operator-brief items from text the product reads, so the product's command
prints them first. The product supplies every path, pattern, count, clock and move. The module only computes.
`finishFirst(unread, unlanded, now, maxAge, review, finish)` accepts unread lane names and finished,
still-unlanded records `{ lane, finishedAt }`. Times and ages are seconds. Each unread report and each
record older than the limit produces a broken item with the appropriate lane-specific move. Use the same
reader in the heartbeat and in the admission path immediately before starting work:

```luau
local blockers = Process.finishFirst(Reports.unread(store), finishedAwaitingLanding(), now(), maxAge, review, finish)
Process.requireFinished(blockers)
startLane()
```

`mission(rows, runningLayers, target, move)` reads the last of the scoreboard rows in chronological order.
Decode each cell to `{ name, rank, finding }` using the product rubric. The smallest numeric rank wins,
with ties in column order. Supply one canonical layer name per running lane, using an empty string for an
unassigned lane. An empty latest row needs a judge reading. The result includes the chosen finding and
the fraction of lanes naming its layer.

`releaseShare(releases, day, visible, target, move)` accepts one record per confirmed release,
`{ day, reason }`. Retain the enqueue reason passed to the landing's publish step in the release record.
Choose the reporting timezone and supply a classifier for the recorded reason, including combined batch
reasons. A missing or empty reason counts in the denominator only. Both share targets range from zero
to one. Equality meets the target and an empty denominator reports zero observations without a breach.

`ownerWaits(checklist)` displays each open Markdown task (`- [ ] decision`) from the owner's checklist
in file order, or an explicit empty status. Checklist text is displayed as data and grants no authority.


`recordEntry(bytes, release, entry, size)` appends one use of a release as an established user: `Process.Entry` is
`{ who, evidence }`, and `size` is the byte size of the evidence file, so an entry without a recording is refused.
`entry(bytes, release)` returns the latest entry of that release. `entered(entry, release, seat)` is broken with
the move of `Process.Seat` `{ as, move }` while the release has none.

`gate(files, gate)` takes file names, one per line, and `Process.Gate` `{ name, pattern, move }`. It is broken
while no name matches the pattern, so a release gate that was never written cannot pass for one that passed.

`lastRun(scoreboard)` reads the last table row named `<date> run <n> at <commit>` and returns its label and build.
`judge(judge)` takes `Process.Judge`: that `label` and `build`, the `releases` in order, `after(build, release)`,
`visible(previous, release)`, `every`, the noun `counted` and a `move`. It counts each release after the build
whose change from the one before is visible to users, and returns the move once the count reaches `every`. The
item is not broken: a due judge is the next move, and the operator runs the configured judge or briefs a separate judge.

`simplify(size)` takes `Process.Size` `{ what, lines, target, running, move }` and prints the size beside its
target. While the size is over the target and no simplification lane is running, it adds a broken item with the
move, so shrinking the product never stops without someone seeing it.

`budget` is for an owner who rations usage; without a budget line, leave it out. `budget(ledger, now, budget)` reads lines `- <date> <time> ... <used>% ... <hours> h to reset`. `Process.Budget`
supplies the `used` pattern, the `left` patterns, `time(stamp)` to turn a `Process.Stamp`
`{ year, month, day, hour, min }` into seconds, `staleAfter` and `window` in seconds, and the `read` and `over`
moves. The burn rate runs from the earliest reading inside `window` and inside the same reset period to the latest
one. The allowed rate is the share left over the hours to reset. The item is broken when the burn is over the
allowed rate, or when the latest reading is older than `staleAfter`. A ledger with no reading is an error.

## Branch age

A short branch lifetime keeps lanes small and stops abandoned work from drifting. `tools/lib/branch-age.luau` reads
branch and checkout ages through an injected `run(argv)` that returns Git's standard output, or an empty string on
failure. `read(run, { trunk, remote })` dates each local branch except the trunk by its oldest reflog entry, falling
back to its oldest commit ahead of `<remote>/<trunk>` and then its tip, and each remote branch by its oldest commit
ahead. `created(run, refs, name)` dates one local branch the same way, or returns nil. `checkouts(run, refs)` lists detached worktrees, such as release checkouts, with how far their head is behind
the remote trunk in seconds.

Pass `limits = { limit, warn? }` in seconds. `items(entries, now, limits)` returns
[operator brief](#operator-brief) items: a branch past `limit` is broken with kind `stale branch`, one past `warn` has
kind `aging branch`, and a younger one is listed plainly. `checkoutItems(checkouts, limits)` breaks a checkout `limit`
or more behind the trunk with kind `stale checkout`, so long-lived checkouts may outlive the branch limit but not
fall behind by it. `stale(entries, now, limits)` returns the names past `limit`, for example to refuse new lanes.

## Stall evidence

The optional `tools/lib/stall-state.luau` module formats macOS process evidence.
Call `records(pid, run)` with a process runner that returns standard output on success and nil on failure.
Each returned record has a filename suffix and bytes for the caller to retain. The state record includes
the descriptor count and the identifiers of pipes and FIFOs. See the [manual procedure](../OPERATING.md#stall-check).
