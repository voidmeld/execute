# Operator reference

## Operator brief

`tools/lib/lane-reports.luau`: `unread(store)` lists unacknowledged reports; `acknowledge(store, lane)` records the SHA-256 digest and returns the report.

`tools/lib/operator-brief.luau` derives the next move from live state:
- `compose(sources, idle, limit)`: prints `Next` (first broken move, then first other move, then `idle`), `Broken` (all broken items), then up to `limit` items per source; collapses items sharing `kind` + `lane` + broken state; turns throwing sources into broken items.
- `branches(lanes, host)`: lane branches ahead of trunk with `ahead`, `behind`, `landed`, `parent`, and `moved`.
- `lanes(lanes, host, branches)`: working, quiet (`quietAfter`), capped, reported, stacked, and unowned lanes.
- `landings(lanes, host, branches)`: waiting/running landings, dead landing processes, and latest branch failures.
- `routing(routes)`: one line with each helper engine and its model tiers in order.
- `release(release)`: the live release, its entry result, commits since it and a separate hold. `alert(release, now)` returns one urgent line until the live release passes entry.
- `velocity(label, tally, previous?)`: the [checklist](product-kit.md#acceptance-and-scenario-checks) line with changes since the previous line you saved.
- `cadence(cadence)`: makes a whole review due after `everyDays`, or once every gap listed below its latest `<completed> YYYY-MM-DD` line has landed. List gaps as table rows that start ``| 1 | `lane` |``.
- `prepend(brief, next)`: puts urgent lines above the composed next move.

## Operator process

`tools/lib/operator-process.luau` turns [six-point process](../quality-loop.md#process) facts into brief items (pure compute):
- `finishFirst(unread, unlanded, now, maxAge, review, finish)` + `requireFinished(blockers)`: blocks new work on unread reports or stale finished lanes.
- `mission(rows, runningLayers, target, move)`: lowest-ranked layer of latest scoreboard row vs. share of running lanes.
- `releaseShare(releases, day, visible, target, move)`: user-visible share of day's releases vs. `target`.
- `ownerWaits(checklist)`: open `- [ ]` lines from owner checklist (data only, no authority).
- `escalate(blockers, now, afterSeconds, move)`: surfaces blockers open at least `afterSeconds` as broken items with an escalation action.
- `recordEntry(bytes, release, entry, size)`, `entry(bytes, release)`, `entered(entry, release, seat)`: verifies established-user entry with nonempty recording.
- `gate(files, gate)`: verifies a file matches the release gate pattern.
- `lastRun(scoreboard)`, `judge(judge)`: counts visible releases since last judged build; surfaces move at `every`.
- `simplify(size)`: prints size vs. target; broken if over target with no simplification lane running.
- `budget(ledger, now, budget)`: compares burn rate in `window` against remaining share/hours; broken if over or older than `staleAfter`.

## Branch age

`tools/lib/branch-age.luau`: `read(run, { trunk, remote })` and `created(run, refs, name)` date branches (oldest reflog -> oldest commit ahead -> tip); `checkouts(run, refs)` measures detached worktree lag behind trunk. `items(entries, now, { limit, warn? })` and `checkoutItems(checkouts, limits)` emit `stale branch` / `aging branch` / `stale checkout` brief items; `stale(entries, now, limits)` returns overdue branch names.

## Stall evidence

`tools/lib/stall-state.luau`: `records(pid, run)` captures macOS `lsof` (`.lsof.txt`) and `ps` + FD/pipe/FIFO summary (`.state.txt`). `detect(workers, now, policy, alive?)` flags dead, runtime-capped and quiet workers; `reap` passes each finding to an injected cleanup callback. See [stall check](../OPERATING.md#stall-check).

## Idle memory and orphaned daemons

`HostLoad.bloatSystem(names, limits?)` (`tools/lib/host-load.luau`) reads macOS physical footprint, which includes compressed and swapped memory that resident size omits. It lists named processes above the footprint limit that are old and use little CPU. This is a warning: one CPU sample does not prove a process is unused, so check for unsaved work before closing it.

`StallState.orphans(processes, policy)` (`tools/lib/stall-state.luau`) lists daemons with parent process ID 1, an exact executable name in `policy.names`, the given `uid`, no children and at least `minAgeSeconds` of age.
`reapOrphans(policy, run, signal)` reads the census again before each `TERM` and keeps any process that no longer matches. It returns `nil` if the first census fails.
List only helpers that a client starts and owns. Applications and login services also have parent 1, so never list those.

Pass the results as `bloated` and `orphans` in a [status snapshot](#status-feed). Omit a field that was not measured.

## Status feed

`tools/lib/status-feed.luau`: `formatText` and `formatJson` emit read-only status snapshots covering acceptance, main-branch lag, host load and swap, stalls, bloated idle processes, orphaned daemons, blockers and owner waits. `payload` and `publish` push milestone or blocker events to injected JSON or chat webhooks.
