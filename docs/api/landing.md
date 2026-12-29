# Landing reference

## Reviewed landings on a POSIX host

`landing.command(policy, home, argv)` dispatches `enqueue <lane> [reason]`, `hold <lane>`, `front <lane>`, batch `[--] <lane> [reason]...`, `push`, and `release-done`. Optional policy hooks:
- `report(repo, lane)`: validates [report summary](../helper-brief.md#report-summary) via `lane-reports.summaryProblem`.
- `git(argv, cwd)`: refuses stray `<file>-e` backup files beside tracked files (`landing.strays`).
- `markers(repo)`: moves `<claimed>/<lane>.txt` to `landing` on enqueue and back on unpushed failure (`lane-markers.move`).
- `precheck`: `{ pool, commands(config, name, paths, base, batchSize?), identity?(argv, base), parallel?(argv) }` screens lanes on a priority slot before batching (and at `enqueue` without lock/rebase); consecutive commands where `parallel(argv)` is true run concurrently between serial barriers. `batchSize` counts the distinct lanes in the batch (1 at `enqueue`), so a policy can skip isolated tests that the joined check repeats for a single lane.

Queue (`land-queue`): `enqueue(dir, lane, reason?, now?)` updates a waiting reason in place and refuses running lanes. Other calls: `withdraw`, `hold` (solo next batch), `front` (ahead of ordinary), `waiting`, `inspect(dir, identity)`, `laneState`, `held`, `failed`, `enqueuedOrLanded`, `recent`, and `drain(dir, repo, land, log, identity?, tip?, restack?, maxBatch?, born?, clean?, now?)`. Fixes (`release-outcome.namesFix`) land alone first; `born` orders ordinary entries oldest-branch-first.

`landing.run(policy, home, entries, commands?, peers?, decided?)` fetches trunk, rebases lanes in order, and runs checks and groups. It attributes failures via `policy.suspects` or `policy.groups`, bisects unattributed failures, pushes each verified prefix immediately, and runs one release with joined reasons. A failed release still keeps `LANDED <lane> <tip> release held: <problem>`.

### Sharing checks across worktrees

[check-runner](../../tools/lib/check-runner.luau) caches passing checks per clean Git tree via [pass records](../../extensions/luau/pass-records.luau): `Runner.host(absDir, runtime, capture, fresh?)`, `Runner.check(options, cache, cwd, name, expectedTree?) -> (result, reused)`, `Runner.plan(cache, cwd, names)` (`hits`, `pending`, `passed`), `Runner.run(options)`, `Runner.detail(result)`, `Runner.retryable(result)`.

Under high load (`HostLoad.probe`), retries one timeout or typechecker limit once (inside `alone(work)` when supplied). Never cache or retry publications.

### Landing decisions

`land-batch(base, entries, steps)` is the pure batch planner (`apply`, `check`, `publish`, optional `suspects`, `decided`, `progress`). `landing.command` streams UTC-stamped progress, `failed shard <name>` lines (`land-failure`), and `LANDED`/`FAIL` lines as each lane is decided, writing full failure output to `<queue>/failures/`.

Interrupted batches: `drain` records `LANDED`/`FAIL` lines from the log and requeues clean, unmoved, non-release entries once (`REQUEUED`) when `clean`/`tip` is supplied.

`land-host.new(policy, config)` handles rebase conflicts (`land-conflicts`: backlog union + ignored evidence removal), peer pausing (`lane-peers`), `beforePush`, primary fast-forward, and optional `detach = { state, resume }` (coalesced detached releases in `state/pending` and `state/releases`, settled via `release-done <token>` -> `landing.settle`).

`policy.groups = { rules, named, command?, commands?, impacted?, failed? }` selects check groups from lane briefs, path `rules`, and optional `impacted` ([impacted groups](checks.md#impacted-groups)) for lanes added since the last verified tip.

`Landing.Policy` requires `config(home, lane, reason)`, `lock(repo)`, `queue(repo)`, `commands(config)`, and `peers(config)`. `lane-peers.real(policy, worktrees)` pauses helpers, resources, and `workers` during checks (`withPaused`), sparing trees matched by `policy.exempt` or `policy.excludeTree`; release commands wrap checks in `shipGuard` when `EXECUTE_CHECK_WINDOW` is set.

## Machine-wide check slots

Use [CheckPool](modules.md#toolslibcheck-poolluau) to cap all checks and heavy checks separately across processes, order fast checks shortest-first with `CheckPool.orderByWeight`, and reuse clean-tree passes. Pass `CheckPool.pressureGuard` as `admission` to hold new heavy work while host load or swap pressure exceeds safe limits.

`ops-slots.withRun(dir, priority, count, work)` coordinates heavy checks across worktrees. Reserve before spawning, `adopt` in the child, `release` on exit. Use `ops-slots.withChannel` for isolated named channels and `ops-slots.withAll` for leak-safe exclusive multi-slot acquisition. Priority runs preempt ordinary runs; queued tickets claim the first free slot in their `[first, last]` range. `drainBeforePause` drains all slots before pausing peers. Stale slots recover via PID + start time identity.
