# Operator reference

## Operator brief

`tools/lib/lane-reports.luau`: `unread(store)` lists unacknowledged reports; `acknowledge(store, lane)` records the SHA-256 digest and returns the report.

`tools/lib/operator-brief.luau` derives the next move from live state:
- `compose(sources, idle, limit)`: prints `Next` (first broken move, then first other move, then `idle`), `Broken` (all broken items), then up to `limit` items per source; collapses items sharing `kind` + `lane` + broken state; turns throwing sources into broken items.
- `branches(lanes, host)`: lane branches ahead of trunk with `ahead`, `behind`, `landed`, `parent`, and `moved`.
- `lanes(lanes, host, branches)`: working, quiet (`quietAfter`), capped, reported, stacked, and unowned lanes.
- `landings(lanes, host, branches)`: waiting/running landings, dead landing processes, and latest branch failures.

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

## Pre-judge capture gate

`tools/lib/judge-gate.luau`: `validate(packet, contract, exists)` checks revision alignment, required views and clips, exact viewport sizes, luminance, HUD overlap, frame rate, terminal snaps and custom checks before starting a visual judge. `format(result)` prints a ready line or refusal summary.

## Status feed

`tools/lib/status-feed.luau`: `formatText` and `formatJson` emit read-only status snapshots covering acceptance, main-branch lag, host load and swap, stalls, blockers and owner waits. `payload` and `publish` push milestone or blocker events to injected JSON or chat webhooks.
