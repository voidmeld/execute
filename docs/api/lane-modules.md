# Lane and landing modules

## Lanes

### `tools/lib/lane-operations.luau`

[Dispatching capped lanes](lanes.md#dispatching-capped-lanes), [pausing helpers](lanes.md#pausing-helpers-during-a-landing), [status table](lanes.md#laneoperationsclassify). Types: `LaneOperations.Policy`, `LaneOperations.LandingPause`, `LaneOperations.Caps`, `LaneOperations.Deps`, `LaneOperations.HostConfig`, `LaneOperations.Observation`, `LaneOperations.Status`, `LaneOperations.Harness`, `LaneOperations.NativeHarness`, `LaneOperations.Models`, `LaneOperations.Efforts`, `LaneOperations.Memory`, `LaneOperations.Idle`, `LaneOperations.ResourceProcess`.

- `LaneOperations.run(policy, action, repo, trees, deps, target?, note?)`: Executes `mode`, `tick`, `preview`, `status`, `wait`, `read`, `prompt`, `admit`, `claim`, `close`, `continue`, or `relane`.
- `LaneOperations.host(config) -> Deps`, `LaneOperations.action(argv) -> (string, string?, string?)`, `LaneOperations.dispatchMode(root, default?) -> string`, `LaneOperations.model(models, tier) -> string`, `LaneOperations.effort(efforts, tier, chosen?) -> string?`.
- `LaneOperations.secondaries(deps) -> { Harness }`, `LaneOperations.classify(lane, now, capSeconds) -> Status`, `LaneOperations.capRule(caps) -> string`, `LaneOperations.capSeconds(caps, limit) -> number?`, `LaneOperations.relaneName(name) -> string`.

### `tools/lib/workspace-bootstrap.luau`

[Workspace bootstrap](lanes.md#workspace-bootstrap). Types: `WorkspaceBootstrap.Options`, `WorkspaceBootstrap.Workspace`, `WorkspaceBootstrap.Host`.

- `WorkspaceBootstrap.USAGE`, `WorkspaceBootstrap.parse(arguments, base) -> (Options?, string?)`, `WorkspaceBootstrap.run(options, workspace, host) -> number`.

### `tools/lib/twin-checkout.luau`

[Twin checkout](lanes.md#twin-checkout). Types: `TwinCheckout.Entry`, `TwinCheckout.Snapshot`, `TwinCheckout.Host`, `TwinCheckout.Spec`, `TwinCheckout.Keep`, `TwinCheckout.Reading`, `TwinCheckout.Sync`.

- `TwinCheckout.isCommit(name) -> boolean`, `TwinCheckout.stage(host, spec) -> string`, `TwinCheckout.held(text) -> { [string]: boolean }`, `TwinCheckout.stale(snapshots, held, recent) -> { string }`, `TwinCheckout.prune(host, keep) -> { string }`, `TwinCheckout.sync(sync) -> (string?, string?)`.

### `extensions/luau/lane-hygiene.luau`

[Lane hygiene](lanes.md#lane-hygiene). Types: `LaneHygiene.Config`, `LaneHygiene.Host`.

- `LaneHygiene.run(config, host)`: Inventories worktrees/branches and removes landed idle lane worktrees.

### `tools/lib/lane-hygiene-host.luau`

- `LaneHygieneHost(config, active, notify)`: POSIX host for `LaneHygiene.run`.

### `tools/lib/lane-peers.luau`

Types: `LanePeers.Policy`, `LanePeers.Source`, `LanePeers.Result`, `LanePeers.Commands`, `LanePeers.Detached`, `LanePeers.Release`.

- `LanePeers.source(policy, worktrees, self, list, cwd, inspect, signal, physicalRoot?) -> table`, `LanePeers.real(policy, worktrees) -> table`, `LanePeers.withPaused(source, run) -> T`, `LanePeers.SHIP_WINDOW`, `LanePeers.shipGuard(directory, run, acquireSeconds?) -> T`, `LanePeers.monitorShip(source, log, run) -> T`.

### `tools/lib/lane-reports.luau`

See [Operator brief](operator.md#operator-brief). Type: `LaneReports.Store`.

- `LaneReports.store(root) -> Store`, `LaneReports.unread(store) -> { string }`, `LaneReports.acknowledge(store, lane) -> string`, `LaneReports.SUMMARY`, `LaneReports.lastMessagePath(report) -> string`, `LaneReports.summary(report) -> { string }`, `LaneReports.summaryProblem(report) -> string?`.

### `tools/lib/lane-markers.luau`

Type: `LaneMarkers.Directories`.

- `LaneMarkers.move(from, to, lane) -> boolean`, `LaneMarkers.queued(directories, lane) -> boolean`, `LaneMarkers.returned(directories, lane) -> boolean`.

### `tools/lib/lane-objectives.luau`

- `LaneObjectives.anchors(markdown) -> { [string]: boolean }`, `LaneObjectives.successor(name, taken) -> string`, `LaneObjectives.instruction(objective, path, resource) -> string`, `LaneObjectives.promote(next, queue, enqueued, taken, print)`.

### `tools/lib/lane-process.luau`

Type: `LaneProcess.Entry`.

- `LaneProcess.parsePid(value) -> number`, `LaneProcess.alive(pid) -> boolean`, `LaneProcess.reported(file) -> boolean`, `LaneProcess.tree(census, root) -> { Entry }`, `LaneProcess.processes(root, capture?) -> { Entry }`, `LaneProcess.killTree(root)`.

### `tools/lib/lane-quota.luau`

- `LaneQuota(signals, ignored, retrySeconds) -> function`: Returns `(tail, now) -> number?` exhaustion detector.

### `tools/lib/lane-wait.luau`

Type: `LaneWait.Block`.

- `LaneWait(root, pause, emit, block?)`: Snapshot-diff or blocking wait for lane events.

## Landing

### `tools/lib/landing.luau`

[Reviewed landings](landing.md#reviewed-landings-on-a-posix-host) and [landing decisions](landing.md#landing-decisions). Types: `Landing.Config`, `Landing.Entry`, `Landing.Outcome`, `Landing.Decision`, `Landing.LaneDiff`, `Landing.Policy`.

- `Landing.command(policy, home, args) -> (boolean, string)`, `Landing.run(policy, home, entries, commands?, peers?, decided?) -> Outcome`, `Landing.push(policy, config, commands?) -> string`, `Landing.settle(policy, home, token, commands?) -> string`, `Landing.strays(git, worktree) -> { string }`, `Landing.USAGE`.

### `tools/lib/land-queue.luau`

Types: `LandQueue.Request`, `LandQueue.Land`, `LandQueue.Tip`, `LandQueue.Restack`, `LandQueue.Born`, `LandQueue.Clean`.

- `LandQueue.enqueue(dir, lane, reason?, now?) -> string`, `LandQueue.withdraw(dir, lane) -> string?`, `LandQueue.hold(dir, lane) -> string`, `LandQueue.front(dir, lane) -> string`, `LandQueue.drain(dir, repo, land, log, identity?, tip?, restack?, maxBatch?, born?, clean?, now?)`, `LandQueue.inspect(dir, identity) -> table`.
- `LandQueue.laneState(dir, lane) -> table`, `LandQueue.waiting(dir) -> number`, `LandQueue.held(dir) -> { [string]: boolean }`, `LandQueue.failed(dir) -> { [string]: boolean }`, `LandQueue.enqueuedOrLanded(dir) -> { [string]: string }`, `LandQueue.conflicted(history, lane) -> boolean`, `LandQueue.recent(dir) -> { string }`.

### `tools/lib/land-host.luau`

Types: `LandHost.Policy`, `LandHost.Detach`, `LandHost.Deps`.

- `LandHost.new(policy, config, injected?) -> Commands`.

### `tools/lib/land-batch.luau`

Types: `LandBatch.Entry`, `LandBatch.Decision`, `LandBatch.Steps`, `LandBatch.Outcome`.

- `LandBatch(base, entries, steps) -> Outcome`: Pure batch planner with attribution and bisection.

### `tools/lib/land-precheck.luau`

- `LandPrecheck(pool, names, check, fail)`: Parallel priority-slot precheck runner.

### `tools/lib/land-lock.luau`

Type: `LandLock.Identity`.

- `LandLock.with(path, lane, work) -> T`, `LandLock.owner(pid, identity?) -> string?`, `LandLock.alive(marker, identity?) -> boolean`, `LandLock.entries(path) -> { DirectoryEntry }`, `LandLock.occupied(path, identity?) -> boolean`, `LandLock.tryTake(staging, path, identity?) -> boolean`.

### `tools/lib/land-conflicts.luau`

Type: `LandConflicts.Policy`.

- `LandConflicts.resolve(policy, cwd, run) -> boolean`.

### `tools/lib/land-failure.luau`

- `LandFailure.names(detail) -> { shards, cases }`, `LandFailure.shards(detail) -> { { name, reason, cases } }`, `LandFailure.shardLines(detail) -> { string }`, `LandFailure.summary(detail, log?) -> string`, `LandFailure.brief(detail) -> string`, `LandFailure.record(dir, lane, detail) -> string?`.

### `tools/lib/ops-slots.luau`

[Machine-wide check slots](landing.md#machine-wide-check-slots). Types: `OpsSlots.Reserve`, `OpsSlots.Pool`.

- `OpsSlots.limit(value, default) -> number`, `OpsSlots.priority(trunk, releaseTrees, requested) -> boolean`, `OpsSlots.withRun(root, priority, limit, work, identity?, waitForSlot?) -> T`, `OpsSlots.withChannel(root, channel, slots, priority, work, shard?, identity?, waitForSlot?) -> T`. `OpsSlots.withAll(root, count, priority, work, shard?, identity?, waitForSlot?) -> T`, `OpsSlots.adopt(root, ticket, identity?)`, `OpsSlots.release(root, ticket)`, `OpsSlots.drainBeforePause(pool, pause, work) -> T`.

### `tools/lib/ops-files.luau`

- `OpsFiles.sha256(body) -> string`, `OpsFiles.unique() -> string`, `OpsFiles.readFile(path) -> string?`, `OpsFiles.writeFile(path, value)`, `OpsFiles.stringFields(text) -> { [string]: string }`, `OpsFiles.processState(pid, utc?) -> (string?, string?)`.
