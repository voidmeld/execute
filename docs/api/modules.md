# Module reference

Lists every export of the host modules (load via `require("@execute/<path>")` without `.luau`) and [links to topical pages](#modules-documented-on-topical-pages) for the rest: [product kit](product-kit.md), [landing](landing.md), [lanes](lanes.md), [release](release.md), [Roblox](roblox.md), [operator](operator.md), [checks](checks.md), [packages](packages.md).

## Modules documented on topical pages

| Module | Name | Page |
| --- | --- | --- |
| `extensions/luau/attribute-access.luau` | `AttributeAccess` | [Attribute access](checks.md#attribute-access) |
| `extensions/luau/call-scanner.luau` | `CallScanner` | [Call scanner](checks.md#call-scanner) |
| `extensions/luau/git-batch.luau` | `GitBatch` | [Working-tree blob IDs](release.md#working-tree-blob-ids) and [frozen files](release.md#frozen-files-and-independent-place-jobs) |
| `extensions/luau/impacted-groups.luau` | `ImpactedGroups` | [Impacted groups](checks.md#impacted-groups) |
| `extensions/luau/pin-links.luau` | `PinLinks` | [Impact inputs](checks.md#impact-inputs) |
| `extensions/luau/register-limit.luau` | `RegisterLimit` | [Register limit](checks.md#register-limit) |
| `extensions/luau/scoped-checks.luau` | `ScopedChecks` | [Scoped checks](checks.md#scoped-checks) |
| `extensions/luau/scan-roots.luau` | `ScanRoots` | [Impact inputs](checks.md#impact-inputs) |
| `extensions/luau/silent-fallbacks.luau` | `SilentFallbacks` | [Silent fallbacks](checks.md#silent-fallbacks) |
| `extensions/luau/source-scan.luau` | `SourceScan` | [Source scan](checks.md#source-scan) |
| `extensions/luau/worker-setup.luau` | `WorkerSetup` | [Worker setup](lanes.md#worker-setup) |
| `extensions/roblox/open-cloud.luau` | `OpenCloud` | [Open Cloud](roblox.md#open-cloud) |
| `extensions/roblox/place-transaction.luau` | `PlaceTransaction` | [Place transactions](roblox.md#publish-several-places-as-one-transaction) |
| `extensions/roblox/project-links.luau` | `ProjectLinks` | [Impact inputs](checks.md#impact-inputs) |
| `extensions/roblox/publish-targets.luau` | `PublishTargets` | [Publish targets](roblox.md#publish-targets) |
| `extensions/roblox/publish-smoke.luau` | `PublishSmoke` | [Post-publish smoke](roblox.md#post-publish-smoke) |
| `tools/lib/release-candidate.luau` | `ReleaseCandidate` | [Release candidates](release.md#release-candidates) |
| `tools/lib/release-plan.luau` | `ReleasePlan` | [Release plan](release.md#release-plan) |
| `tools/lib/phase-timing.luau` | `PhaseTiming` | [Phase timing](release.md#phase-timing) |

## Entry points and building blocks

Prefer entry points (`ProductScaffold.plan`, `ProductLint.audit`, `ProductSeat.sources`, `ChecklistHost.{burndown,features}`, `LaneOperations.{run,host}`, `Landing.command`, `LandHost.new`, `PlaceTransaction.new`, `Promotion.{sequence,supervise}`, `ReleasePipeline.run`, `ReleaseJournal.record`, `OpsRetention.run`, `OperatorBrief.compose`, `Runner.check`, `CheckResult`). Other modules are internal building blocks.

## Product kit

### `tools/lib/product-scaffold.luau`

[Product kit](product-kit.md#product-kit). Types: `ProductScaffold.File` (`{ path, text }`), `ProductScaffold.Host` (`{ exists, write }`).

- `ProductScaffold.plan(rev, read, ecosystem?) -> { File }`: Plans scaffold files from templates (throws on invalid `rev`; `ecosystem` adds Roblox ecosystem pins, Rojo project, starters, lint config).
- `ProductScaffold.write(files, host) -> { string }`: Writes missing files; returns untouched existing paths.

### `tools/lib/product-lint.luau`

[Product checks](product-kit.md#product-checks). Types: `ProductLint.Entry`, `ProductLint.Disk`, `ProductLint.DefinitionsLock`, `ProductLint.DefinitionsHost`.

- `ProductLint.aliases(source) -> { [string]: string }`: Parses string `aliases` from Luau config.
- `ProductLint.imports(root, used)`: Marks required packages (alias or `packages/<name>`) in `used`.
- `ProductLint.installedMount(configured, name, revision) -> (string?, string?)`: Validates `packages/<name>` or `.lpm/<name>@<revision>` alias.
- `ProductLint.installedRules(mount, disk) -> { string }`: Sorted lint rule files shipped by package.
- `ProductLint.audit(pins, configured, used, registered, rules) -> { string }`: Sorted failures for unbound, unregistered-rule, or unused pins.
- `ProductLint.compare(current, limits) -> ({ string }, { string })`: Keys exceeding limit (messages) and keys below limit.
- `ProductLint.rojoRuntimePaths(projectSource) -> { string }`: Sorted non-vendored `$path` values in Rojo JSON.
- `ProductLint.runtimeAliasAudit(files, read, roots) -> { string }`: Flags Lute-only `@alias` requires (outside `@self`/`@game`) under runtime roots.
- `ProductLint.runtimeFiles(files, roots) -> ({ string }, { string })`: Splits files into Rojo runtime files vs. others.
- `ProductLint.definitions(lock, host) -> (string?, string?)`: Fetches/verifies locked SHA-256 definitions file.
- `ProductLint.duplicates(lock) -> { string }`: Sorted failures for packages resolved at multiple revisions in lock text.

### `tools/lib/product-seat.luau`

[Product seat](product-kit.md#product-seat). Type: `ProductSeat.Host` (`{ brief, reports, read, mode?, features? }`).

- `ProductSeat.sources(lanes, host, inbox?) -> { Source }`: Builds `[Dispatch?, Reports, Landings, Lanes, Owner, Supervisor?, Acceptance, Features?]` sources.

### `tools/lib/checklist.luau`

[Acceptance checks](product-kit.md#acceptance-and-scenario-checks) and [feature map](product-kit.md#feature-map). Types: `Checklist.Row`, `Checklist.Tally`, `Checklist.File`, `Checklist.Index`, `Checklist.FeatureColumns`, `Checklist.Finding`, `Checklist.FeatureMap`, `Checklist.Registration`, `Checklist.Evaluator`, `Checklist.Known`, `Checklist.Pins`.

- `Checklist.STATUSES`: Frozen `{ "pass", "source-pass", "partial", "fail", "unmeasured" }`.
- `Checklist.FEATURE_COLUMNS`: Default `{ id, acceptance, check, paths }`.
- `Checklist.cells(line) -> ({ string }, boolean)`: Trimmed cells of a row that starts with a pipe, and whether the row is closed.
- `Checklist.status(text) -> string`: Leading status word or `other`.
- `Checklist.files(entry, read?) -> { File }`: Returns entry or linked ledger files (throws on broken link / missing table).
- `Checklist.ledger(source) -> { Row }`: Parses and validates 5-column ledger (throws `<path>:<line>: <fact>`).
- `Checklist.rows(text, idPattern, path?) -> { Row }`: Extracts matching rows without validation (`mixed` flags dubious pass cells).
- `Checklist.citations(cell) -> ({ string }, boolean)`: Cited names before `new:` and whether `new:` appeared.
- `Checklist.evaluators(files, registrations) -> Known`: Maps registered check names to `{ path, line, runner? }`.
- `Checklist.pins(rows, known, baseline) -> Pins`: Verifies [cited names run](product-kit.md#pinning-rows-to-checks-that-run) and unpinned <= `baseline`.
- `Checklist.pinLine(label, pins) -> string`: Formats unpinned/baseline/findings counts.
- `Checklist.tally(rows) -> Tally`, `Checklist.line(label, tally) -> string`, `Checklist.lines(label, rows) -> { string }`: Counts and formats burn-down lines.
- `Checklist.featureMap(ledgers, files, exists, columns?) -> FeatureMap`, `Checklist.featureLine(label, map) -> string`: Cross-checks features against ledger and disk.

### `tools/lib/checklist-host.luau`

Type: `ChecklistHost.PinPolicy` (`{ ledger, idPattern?, registrations, baseline }`).

- `ChecklistHost.burndown(ledger, rerun) -> number`: Prints burn-down (0) or error + rerun (1).
- `ChecklistHost.featureMap(root, ledger, paths, columns?) -> FeatureMap`: Reads ledger and feature files/dirs under `root`.
- `ChecklistHost.evaluators(root, registrations) -> Known`: Scans Git files under `root` for `Checklist.evaluators`.
- `ChecklistHost.pins(root, policy, write, rerun) -> number`: Checks pins (returns 0/1); `write` lowers baseline on clean run.
- `ChecklistHost.features(ledger, paths, columns, rerun) -> number`: Runs feature check and prints findings/counts (returns 0/1).

### `tools/lib/land-evidence.luau`

[Landing evidence](product-kit.md#landing-evidence). Types: `Evidence.Policy`, `Evidence.Waivers`, `Evidence.Waiver`, `Evidence.Entry`, `Evidence.Disk`.

- `Evidence.problem(policy, report, paths, changes, files, folder, lane?) -> string?`: First evidence problem or `nil`.
- `Evidence.report(policy, run, disk) -> function`: Builds `(repo, lane) -> string?` callback for the `report` field of `Landing.Policy`.

### `tools/lib/cli-harnesses.luau`

Types: `CliHarnesses.Models`, `CliHarnesses.Efforts`, `CliHarnesses.Options`, `CliHarnesses.Harness`.

- `CliHarnesses.LIMITS`, `CliHarnesses.ANTIGRAVITY_LIMITS`, `CliHarnesses.IGNORED`: Frozen quota-detection pattern lists.
- `CliHarnesses.codex(options) -> Harness`, `CliHarnesses.claude(options) -> Harness`, `CliHarnesses.antigravity(options) -> Harness`: Built-in CLI harness builders (`retrySeconds` defaults to 3600).

### `tools/lib/antigravity-harness.luau`

Drives local language-server conversations (`tools/antigravity-helper.luau`). Types: `AntigravityHarness.Post`, `AntigravityHarness.Deps`, `AntigravityHarness.Connection`, `AntigravityHarness.Outcome`, `AntigravityHarness.Step`, `AntigravityHarness.Request`, `AntigravityHarness.Result`, `AntigravityHarness.Models`, `AntigravityHarness.Efforts`, `AntigravityHarness.Harness`, `AntigravityHarness.HarnessOptions`.

- `AntigravityHarness.MODELS`, `AntigravityHarness.EXHAUSTED`: Default tier models and quota-exhausted prefix.
- `AntigravityHarness.fileUri(path) -> string`: Percent-encoded `file://` URI for absolute `path`.
- `AntigravityHarness.call(connection, method, body) -> (object?, string?)`: JSON RPC call with token redaction.
- `AntigravityHarness.connect(home, deps) -> (Connection?, string?)`: Discovers running server and model catalog.
- `AntigravityHarness.resolveModel(catalog, name) -> (string?, string?)`: Resolves `flash_lite`/`flash`/`pro`/catalog ID and checks quota.
- `AntigravityHarness.step(value) -> Step`, `AntigravityHarness.verdict(steps, runState, helpers) -> (Outcome?, string)`: Reduces steps to `done`/`blocked`/`failed`/`nil`.
- `AntigravityHarness.start(connection, request) -> (string?, string?)`, `AntigravityHarness.cancel(connection, conversation) -> string?`, `AntigravityHarness.wait(connection, conversation, request, deps) -> Result`: Starts, cancels, and polls conversations.
- `AntigravityHarness.parseArgs(args) -> (Request?, string?, string?)`, `AntigravityHarness.harness(options) -> Harness`: CLI parser and `LaneOperations` harness builder.

## Checks

### `tools/lib/check-result.luau`

- `CheckResult(name, findings)`: Prints findings and exits 1 if nonempty, else prints `<name>: ok`.

### `extensions/luau/command-fake.luau`

`CommandFake.new(steps)` returns a `CommandFake.Fake` that replays a sequence without starting processes.
Each `CommandFake.Step` contains a `CommandFake.Call` (argv array, optional cwd and optional input string) plus a Lute process result.
`CommandFake.result(stdout, failure?)` builds a success or, with a failure string, an exit-code-1 result with that stderr.

Inject `fake.run` in place of a process runner or `fake.batch` into GitBatch. The runner checks argv and cwd and ignores other options.
The batch adapter checks argv and exact stdin and discards stdout on failure.
Both record attempts in `fake.calls` and raise on unexpected commands. Call `fake.assertDone()` to detect skipped steps.

```luau
local CommandFake = require("@execute/extensions/luau/command-fake")
local fake = CommandFake.new({
    { argv = { "git", "status", "--porcelain" }, cwd = "repo", result = CommandFake.result("") },
})
local status = fake.run({ "git", "status", "--porcelain" }, { cwd = "repo" })
assert(status.stdout == "")
fake.assertDone()
```

### `tools/lib/command-result.luau`

Single verdict for `process.run` results (handles Lute signal/timeout quirks; enforced by `check-command-results`). Type: `CommandResult.Ended`.

- `CommandResult.code(result) -> number`: 124 on timeout, `128 + signal` on signal, else exit code (never 0 if `ok == false`).
- `CommandResult.passed(result) -> boolean`, `CommandResult.timedOut(result) -> boolean`, `CommandResult.interruption(result) -> string?`, `CommandResult.settle(result) -> result`.

### `tools/lib/check-pool.luau`

Use one directory and matching total and heavy limits across processes. Each process can set its own worker count.

- `CheckPool.limits(options?) -> Limits` parses positive integer strings from `CheckPool.LimitOptions`. The defaults are `CheckPool.DEFAULT_TOTAL` (4) and `CheckPool.DEFAULT_HEAVY` (2). Set `defaultTotal` or `defaultHeavy` to override them. In `CheckPool.Limits`, `jobs` defaults to `total`, which caps both `jobs` and `heavy`.
- `CheckPool.pressureGuard(probe, limits?, gateLight?, options?) -> Admission` returns a `CheckPool.Admission` guard using `HostLoad.overloaded`. Probes cache for `CheckPool.DEFAULT_SAMPLE_SECONDS` (5s) unless `CheckPool.PressureGuardOptions` sets `sampleSeconds`. Set `patienceSeconds`, `clock`, `onHold` and `onWaive` to proceed under pressure after waiting; pass `gateLight = true` to gate light work too.
- `CheckPool.withSlot(pool, heavy, work)` returns the work result. Heavy work reserves a heavy slot before a total slot. Both release in reverse order even on error. Supply `directory` in `CheckPool.Pool` and optionally `limits`, `priority`, `shard`, `identity`, `waitForSlot`, `admission`, `maxWaitSeconds` and `clock`.
- `CheckPool.run(pool, phases, options?) -> Outcome` takes ordered groups of `CheckPool.Job` values with a unique `id`, a `run` function that raises on failure and an optional `heavy` flag. Put fast checks first with `CheckPool.orderByWeight(jobs, weights, fastThreshold?)` (default 5s: fast jobs shortest-first, remaining jobs longest-first). Each phase starts the first job with capacity and drains before the next phase. Set `failFast = false` in `CheckPool.RunOptions` to continue after failures. The optional `onFinish` receives a `CheckPool.Finished` event. Reporter errors propagate after active jobs drain. `CheckPool.Outcome` lists passing IDs, `CheckPool.Failure` records and durations in seconds excluding slot waits.
- `CheckPool.reuse(targets, lookup, eligible?) -> Reuse` passes eligible names to a lookup returning a `CheckPool.PassPlan` such as `Runner.plan(cache, cwd, names)`. The returned `CheckPool.Reuse` keeps target order in `run` and `reused`. Call `record(outcome.passed)` to save only eligible pending passes.

### `tools/lib/check-runner.luau`

[Sharing checks](landing.md#sharing-checks-across-worktrees). Types: `Runner.Result`, `Runner.Alone`, `Runner.Options`, `Runner.Cache`.

- `Runner.host(root, runtime, capture, fresh?) -> Cache`: File-backed 2-day pass cache.
- `Runner.plan(cache, cwd, names) -> table`: Returns `{ tree, hits, pending, passed }`.
- `Runner.run(options) -> Result`: Runs with load logging and 1 high-load retry for retryable failures (uses [`CommandResult.code`](#toolslibcommand-resultluau)).
- `Runner.check(options, cache, cwd, name, expectedTree?) -> (Result, boolean)`: Returns cached pass or runs and records.
- `Runner.detail(result) -> string`, `Runner.retryable(result) -> boolean`.

### `tools/lib/host-load.luau`

Types: `HostLoad.Sample`, `HostLoad.Probe`, `HostLoad.Swap`, `HostLoad.SwapProbe`, `HostLoad.MemoryPressureProbe`, `HostLoad.Pressure`, `HostLoad.PressureLimits`, `HostLoad.Footprint`, `HostLoad.Footprints`, `HostLoad.FootprintProbe`, `HostLoad.IdleLimits`, `HostLoad.Bloat`, `HostLoad.BloatProbe`.

- `HostLoad.DEFAULT_MAX_LOAD_RATIO`, `HostLoad.DEFAULT_MAX_SWAP_RATIO`, `HostLoad.DEFAULT_MIN_FREE_SWAP_MIB`, `HostLoad.DEFAULT_MAX_MEMORY_PRESSURE`: Default admission pressure ceilings (dynamic macOS swap skips fixed-swap ratio and free floors unless overridden).
- `HostLoad.probe(capture) -> Probe`, `HostLoad.system`, `HostLoad.high(sample) -> boolean`, `HostLoad.describe(sample) -> string`.
- `HostLoad.parseSwap(output) -> Swap?`, `HostLoad.swapProbe(capture) -> SwapProbe`, `HostLoad.swapSystem`, `HostLoad.parseMemoryPressure(output) -> number?`, `HostLoad.memoryPressureProbe(capture) -> MemoryPressureProbe`, `HostLoad.memoryPressureSystem`, `HostLoad.pressureSystem() -> Pressure`, `HostLoad.overloaded(pressure, limits?) -> string?`, `HostLoad.describeSwap(swap) -> string`, `HostLoad.describeMemoryPressure(level) -> string`.
- `HostLoad.DEFAULT_MAX_IDLE_FOOTPRINT_MIB`, `HostLoad.DEFAULT_MAX_IDLE_CPU_PERCENT`, `HostLoad.DEFAULT_MIN_IDLE_AGE_SECONDS`: Defaults for [idle memory warnings](operator.md#idle-memory-and-orphaned-daemons) (4096 MiB, 25%, 3600s).
- `HostLoad.parseFootprints(output) -> Footprints`, `HostLoad.footprintProbe(capture) -> FootprintProbe`, `HostLoad.footprintSystem`: Read macOS physical footprint and compressed memory by process ID.
- `HostLoad.bloated(processes, footprints, limits?) -> { Bloat }`, `HostLoad.bloatProbe(capture) -> BloatProbe`, `HostLoad.bloatSystem`, `HostLoad.describeBloat(item) -> string`: Name old, quiet processes above the footprint limit. A probe returns `nil` when the host cannot be read.

### `tools/lib/analysis-ratchet.luau`

[Analysis ratchet](checks.md#analysis-ratchet). Types: `AnalysisRatchet.Result`, `AnalysisRatchet.Counts`, `AnalysisRatchet.Growth`, `AnalysisRatchet.Analysis`, `AnalysisRatchet.Scope`, `AnalysisRatchet.BaselineOptions`.

- `AnalysisRatchet.errors(output, scope?) -> Counts`, `AnalysisRatchet.total(counts) -> number`, `AnalysisRatchet.growth(candidate, baseline) -> { Growth }`, `AnalysisRatchet.fresh(output, root, baseline, baselineRoot) -> { string }`, `AnalysisRatchet.analyze(run, log, attempts?) -> Analysis`, `AnalysisRatchet.ceiling(count, contents, previous?) -> (boolean, string)`, `AnalysisRatchet.needsBaseline(candidate, limit) -> boolean`, `AnalysisRatchet.withBaselineWorktree(options, work) -> T`.

### `tools/lib/bloat-check.luau`

[Bloat check](checks.md#bloat-check). Types: `BloatCheck.Policy`, `BloatCheck.Rule`, `BloatCheck.Literals`, `BloatCheck.Dates`, `BloatCheck.Report`, `BloatCheck.Finding`, `BloatCheck.Tree`, `BloatCheck.CachedFile`, `BloatCheck.Cache`.

- `BloatCheck.policy(value) -> Policy`: Validates a loaded policy table and fills omitted sections. Throws the field and the expected value.
- `BloatCheck.audit(policy, paths, read) -> Report`, `BloatCheck.auditCached(policy, paths, read, keyOf?, cache?) -> (Report, Cache)`: Findings by path, tree totals and overall counts; `auditCached` reuses per-file summaries when `BloatCheck.fingerprint(policy)` and `keyOf(path)` match. `BloatCheck.check(config) -> ({ string }, Report?)` runs the policy file named by `config.policy` on the repository without a cache and returns printable findings.
- `BloatCheck.matches(path, glob) -> boolean`, `BloatCheck.literalShare(text) -> number`: The path rule and the measured share, for choosing policy values.

### `tools/lib/derived-cache.luau`

[Derived outputs](checks.md#derived-outputs). Types: `DerivedCache.Unit`, `DerivedCache.Input`, `DerivedCache.Entry`, `DerivedCache.Host`, `DerivedCache.Mode`, `DerivedCache.Cache`, `DerivedCache.Status`, `DerivedCache.Outcome`.

- `DerivedCache.digest(unit, inputs, tools, hash) -> string`, `DerivedCache.current(host, cache, unit, digest) -> boolean`, `DerivedCache.trim(host, cache, unit) -> number`, `DerivedCache.stage(host, cache, mode, units, digestOf) -> { Outcome }`, `DerivedCache.run(host, cache, mode, stages, digestOf) -> ({ Outcome }, boolean)`.

### `tools/lib/feature-matrix.luau`

[Feature matrix](checks.md#feature-matrix). Types: `FeatureMatrix.Row`, `FeatureMatrix.Column`, `FeatureMatrix.Matrix`, `FeatureMatrix.Report`.

- `FeatureMatrix.audit(files, ids, matrix) -> Report`, `FeatureMatrix.line(label, report) -> string`, `FeatureMatrix.link(cell) -> (string?, string?)`: Text and target of a cell holding one link, `FeatureMatrix.lowest(cell, order) -> (string?, string?)`: Lowest of the `/`-separated grades.

### `tools/lib/markdown-destination.luau`

- `MarkdownDestination.check(source, raw, cache, available) -> string?`, `MarkdownDestination.dirname(path) -> string`.

### `tools/lib/row-merge.luau`

[Row merge driver](checks.md#row-merge-driver). Types: `RowMerge.Result`, `RowMerge.ThreeWay`.

- `RowMerge.merge(base, ours, theirs, threeWay) -> Result`: Merges conflicting hunks of uniquely-keyed Markdown table rows.

### `extensions/luau/pass-records.luau`

[Check reuse](checks.md#check-reuse). Types: `PassRecords.Git`, `PassRecords.Listed`, `PassRecords.Store`, `PassRecords.Records`.

- `PassRecords.name(kind, value) -> string`, `PassRecords.key(git, fresh) -> string?`, `PassRecords.hit(records, key, group, runtime) -> boolean`, `PassRecords.record(records, key, group, runtime)`, `PassRecords.sealed(proof) -> string`, `PassRecords.prune(records, now)`.

### `extensions/luau/unit-reuse.luau`

[Check reuse](checks.md#check-reuse). Types: `UnitReuse.Git`, `UnitReuse.Store`, `UnitReuse.Records`, `UnitReuse.Kind`, `UnitReuse.Hash`, `UnitReuse.Row`, `UnitReuse.Named`, `UnitReuse.Vendored`, `UnitReuse.Tree`, `UnitReuse.Dependencies`, `UnitReuse.Lookup`, `UnitReuse.Plan`.

- `UnitReuse.STALE`, `UnitReuse.commit(git, fresh, runtime?) -> string?`, `UnitReuse.kind(top, probe) -> Kind`, `UnitReuse.literals(text) -> { string }`, `UnitReuse.tree(source, kind, tracked, vendored?) -> Tree`, `UnitReuse.tracked(git) -> { [string]: boolean }?`, `UnitReuse.hash(git, read, masks, inline) -> Hash`.
- `UnitReuse.edges(file, tree) -> { string }`, `UnitReuse.dependencies(entries, tree) -> Dependencies`, `UnitReuse.cause(changed, dependencies) -> string?`, `UnitReuse.stamp(runtime, dependencies, hashes) -> string?`, `UnitReuse.recorded(records, group, unit, stamp) -> ({ string }, boolean)`, `UnitReuse.record(records, group, unit, commit, stamp, now)`, `UnitReuse.plan(lookup) -> Plan`.

### `extensions/luau/config-source.luau`

[Check reuse](checks.md#check-reuse).

- `ConfigSource.aliases(text) -> { [string]: string }`, `ConfigSource.new(read) -> Source`.

### Types of other check modules

See [checks.md](checks.md): `ImpactedGroups.Group`, `ImpactedGroups.Source`, `AttributeAccess.Policy`, `AttributeAccess.Hit`, `AttributeAccess.Entry`, `AttributeAccess.Carried`.

### `tools/lib/repin.luau`

[Repin](../UPGRADING.md#repin). Types: `Repin.Pins`, `Repin.Change`, `Repin.Recorded`, `Repin.Audit`.

- `Repin.pins(manifest) -> Pins`, `Repin.declares(manifest) -> Pins`, `Repin.valid(rev) -> boolean`, `Repin.plan(manifest, requested) -> ({ Change }?, string?)`, `Repin.rewrite(text, change, source?) -> (string, number)`, `Repin.latest(listing) -> string?`.
- `Repin.latestFor(current, listings, explicit) -> { [string]: string }`, `Repin.follow(current, requested, explicit, declared) -> ({ [string]: string }?, string?)`, `Repin.exists(source, rev, fetch) -> (string?, string?)`, `Repin.tagCommit(listing, tag) -> string?`, `Repin.audit(pin, listing, newest) -> (Audit?, string?)`.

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

[Operator brief](operator.md#operator-brief). Type: `LaneReports.Store`.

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

## Release

### `tools/lib/promotion.luau`

[Channel promotion](release.md#channel-promotion). Types: `Promotion.Result`, `Promotion.Outcome`, `Promotion.Beat`, `Promotion.Sequence`, `Promotion.Supervision`, `Promotion.ReadHost`, `Promotion.CheckoutHost`, `Promotion.SourceEntry`, `Promotion.Contains`.

- `Promotion.sequence(spec) -> Outcome`, `Promotion.onRemote(source, remote, contains?) -> boolean`, `Promotion.pinnedRemote(source, remote, contains?) -> function`, `Promotion.cachedRemote(remote, ttlSeconds?, clock?) -> function`, `Promotion.supervise(command, supervision) -> (Result, string?)`, `Promotion.bounded(call, seconds, log?) -> (T?, string?)`, `Promotion.encodeBeat(beat) -> string`, `Promotion.decodeBeat(bytes) -> Beat?`.
- `Promotion.stalled(beat, now) -> string?`, `Promotion.boundedRead(read, path, host) -> string?`, `Promotion.parallel(commands, run) -> { Result }`, `Promotion.staleCheckouts(listing, prefix, keep, modified) -> { string }`.
- `Promotion.pruneCheckouts(host, prefix, keep) -> { string }`, `Promotion.sourceEntries(output, count, nul?) -> { SourceEntry }?`, `Promotion.resolveLfs(bytes, readObject, sha256) -> string`.

### `tools/lib/release-pipeline.luau`

[Release pipeline](release.md#release-pipeline). Types: `ReleasePipeline.Phase`, `ReleasePipeline.Record`, `ReleasePipeline.Frozen`, `ReleasePipeline.Step`, `ReleasePipeline.Check`, `ReleasePipeline.Channel`, `ReleasePipeline.Paths`, `ReleasePipeline.Pipeline`, `ReleasePipeline.Change`, `ReleasePipeline.Extended`, `ReleasePipeline.Git`.

- `ReleasePipeline.run(pipeline, channel, commit, reason) -> Outcome`, `ReleasePipeline.preview(pipeline, channel, commit, files?) -> { string }`, `ReleasePipeline.sequence(sequence, extended?) -> Outcome`, `ReleasePipeline.published(pipeline, channel, commit) -> boolean`.
- `ReleasePipeline.encode(record) -> string`, `ReleasePipeline.decode(bytes, contract, channel) -> Record?`, `ReleasePipeline.resume(pipeline, channel, commit) -> (Record?, string?)`, `ReleasePipeline.save(pipeline, record) -> string?`, `ReleasePipeline.candidate(record) -> Candidate`.
- `ReleasePipeline.diff(before, after) -> { Change }`, `ReleasePipeline.line(label, channel, step) -> string`, `ReleasePipeline.checkout(git, exists, root, commit) -> string?`, `ReleasePipeline.fingerprint(git, root, digest) -> string?`.

### `tools/lib/release-journal.luau`

[Channel promotion](release.md#channel-promotion) and [reading across checkouts](release.md#read-a-release-journal-across-retained-checkouts). Types: `ReleaseJournal.Store`, `ReleaseJournal.RootHost`.

- `ReleaseJournal.attemptPath(canonical, commit, suffix) -> string`, `ReleaseJournal.payloadPath(canonical, commit, extension) -> string`, `ReleaseJournal.statusSuffix(status) -> string`, `ReleaseJournal.observationPath(canonical, commit, status, bytes, digest) -> string`, `ReleaseJournal.write(store, path, bytes) -> string?`, `ReleaseJournal.writeOnce(store, path, bytes) -> string?`.
- `ReleaseJournal.sameDocument(left, right) -> boolean`, `ReleaseJournal.writeOnceDocument(store, path, bytes) -> string?`, `ReleaseJournal.record(store, canonical, commit, status, bytes, observation, digest) -> (string?, string?)`, `ReleaseJournal.epochSeconds(value) -> number?`, `ReleaseJournal.landedSince(attemptedAt, updateTime) -> (boolean?, number?)`, `ReleaseJournal.rooted(roots, host) -> table`.

### `tools/lib/release-outcome.luau`

[Release outcomes](release.md#release-outcomes). Types: `ReleaseOutcome.Result`, `ReleaseOutcome.Probe`.

- `ReleaseOutcome.classify(value, slowAfter) -> Result`, `ReleaseOutcome.record(bytes, release, probe) -> string`, `ReleaseOutcome.namesFix(reason) -> boolean`, `ReleaseOutcome.refusal(bytes, limit, reason) -> string?`.

### `tools/lib/release-verdict.luau`

[Release verdicts](release.md#release-verdicts). Types: `ReleaseVerdict.Release`, `ReleaseVerdict.Check`, `ReleaseVerdict.Verdict`.

- `ReleaseVerdict(release, verdict, required) -> string?`.

### `tools/lib/revision-files.luau`

[Reading a revision](release.md#read-files-from-a-git-revision). Type: `RevisionFiles.Host`.

- `RevisionFiles.new(host) -> { read, prefetch }`.

### `tools/lib/checkout-check.luau`

[Joining a background check](release.md#join-a-background-checkout-check). Types: `CheckoutCheck.Record`, `CheckoutCheck.Candidate`, `CheckoutCheck.Reader`, `CheckoutCheck.Worker`, `CheckoutCheck.Run`.

- `CheckoutCheck.encode(record) -> string`, `CheckoutCheck.decode(bytes) -> Record?`, `CheckoutCheck.bound(bytes, candidate) -> Record?`, `CheckoutCheck.failed(record, passLine) -> boolean`, `CheckoutCheck.join(reader, path, candidate) -> Record?`, `CheckoutCheck.start(worker) -> Run`.

### `tools/lib/ops-retention.luau`

[Journal retention](release.md#journal-retention). Types: `OpsRetention.Set`, `OpsRetention.Target`, `OpsRetention.Policy`.

- `OpsRetention.entries(root, relative) -> { DirectoryEntry }`, `OpsRetention.run(root, policy, dryRun, completed?) -> { files, bytes }`.

## Roblox

### `extensions/roblox/place-evidence.luau`

[Place publication evidence](roblox.md#place-publication-evidence) and [prepared inputs](roblox.md#bind-prepared-place-inputs). Types: `PlaceEvidence.PreparedPaths`, `PlaceEvidence.PreparedBytes`.

- `PlaceEvidence.exactKeys(value, allowed) -> boolean`, `PlaceEvidence.version(value) -> string?`, `PlaceEvidence.path(universeId, placeId) -> string`, `PlaceEvidence.url(universeId, placeId) -> string`, `PlaceEvidence.matchesResponse(raw, version) -> boolean`, `PlaceEvidence.readback(readPlace, key, universeId, placeId, expectedRoot) -> (object?, string?)`, `PlaceEvidence.prepared(paths, bytes, hash) -> table`, `PlaceEvidence.matchesPrepared(raw, paths, isDigest) -> boolean`.

### `extensions/roblox/place-publication.luau`

[Issuing a publication](roblox.md#issue-one-journaled-place-publication). Types: `PlacePublication.Request`, `PlacePublication.Host`.

- `PlacePublication.run(request, host) -> (string, string, table, string?)`: Returns status (`REFUSED`, `AMBIGUOUS`, `HOLD`, `PUBLISHED`), reason, evidence fields, and optional version.

### `extensions/roblox/place-receipt.luau`

[Retained receipts](roblox.md#read-retained-place-receipts). Type: `PlaceReceipt.Contract`.

- `PlaceReceipt.decode(bytes, contract) -> (object?, string?)`: Validates stored receipt (`PENDING`, `REFUSED`, `AMBIGUOUS`, `HOLD`, `PUBLISHED_AWAITING_PLAYER`, `VERIFIED`).

### `extensions/roblox/prepared-publish.luau`

[Prepared publish](roblox.md#prepared-publish). Types: `PreparedPublish.Publish`, `PreparedPublish.Target`, `PreparedPublish.Policy`, `PreparedPublish.Host`, `PreparedPublish.Input`, `PreparedPublish.Outcome`.

- `PreparedPublish.check(policy, host, input) -> Outcome`, `PreparedPublish.run(policy, host, input) -> Outcome`, `PreparedPublish.reconcile(policy, host) -> Outcome`, `PreparedPublish.retrying(publish, preflightRefusal, wait, delays) -> Publish`.
- `PreparedPublish.decode(policy, bytes) -> (Object?, string?)`: Validated receipt, `PreparedPublish.version(policy, receipt) -> string?`: Version proven by a published receipt.

### `extensions/roblox/cloud-selftest.luau`

[Cloud self-test](roblox.md#cloud-self-test). Types: `CloudSelfTest.Target`, `CloudSelfTest.Verdict`, `CloudSelfTest.Clock`, `CloudSelfTest.Quota`, `CloudSelfTest.Group`, `CloudSelfTest.Report`, `CloudSelfTest.Groups`.

- `CloudSelfTest.code(template, values) -> string`, `CloudSelfTest.decode(target, marker, results) -> Verdict`, `CloudSelfTest.resolve(stored, fresh) -> Verdict`, `CloudSelfTest.all(targets, limit, boot) -> { Verdict }`, `CloudSelfTest.unproven(verdicts) -> string?`, `CloudSelfTest.line(verdict) -> string`.
- `CloudSelfTest.submit(send, busy, quota, clock) -> T?`, `CloudSelfTest.groups(groups, limit, remote, fallback?) -> Groups`.

### `extensions/roblox/workbench.luau`

[Workbench](roblox.md#workbench). Types: `Workbench.Project`, `Workbench.Observed`, `Workbench.Window`, `Workbench.Moves`, `Workbench.Limits`, `Workbench.OpenHost`, `Workbench.Restart`.

- `Workbench.SOCKETS`, `Workbench.MEMORY`, `Workbench.port(source) -> number?`: Serve port of a Rojo project, `Workbench.mount(source, path) -> string`: Project that serves the tree of another project file, `Workbench.sockets(list, port, studio?) -> (boolean, boolean, number?)`.
- `Workbench.inspect(projects, observed) -> { Window }`, `Workbench.select(windows, names) -> ({ Window }?, string?)`, `Workbench.items(windows, moves, limits) -> { Item }`, `Workbench.open(windows, host) -> string?`, `Workbench.reconnect(windows, close) -> { string }`, `Workbench.restart(steps) -> string?`.

### `extensions/luau/tool-binaries.luau`

- `ToolBinaries.project(macos, fs, process)` takes `require("@std/system").macos` and Lute's filesystem and process modules. Call once from the project root and use the returned `git`, `lute` and `rojo` paths as the first argument of each command.
- `ToolBinaries.resolve(macos, home, manifest, executable)` accepts a platform flag, optional home directory, Rokit file contents and an executable probe.

On macOS, the resolver checks Xcode Git and the exact Lute and Rojo versions under `$HOME/.rokit/tool-storage`.
It recognizes the scaffold's double-quoted `[tools]` pins in `rokit.toml`.
Each missing or unsupported entry keeps its command name for PATH lookup. Other platforms skip probes.

### `extensions/roblox/rojo-endpoint.luau`

[Rojo endpoint](roblox.md#rojo-endpoint).

- `RojoEndpoint.macEditPlace(placeId, universeId) -> ({ string }?, string?)`, `RojoEndpoint.studioPlace(command) -> (string?, string?)`
- `RojoEndpoint.CONFIRMATION`, `RojoEndpoint.project(value) -> (Project?, string?)`, `RojoEndpoint.pin(settings, project, now) -> object`, `RojoEndpoint.pinFile(settingsPath, projectPath, io) -> (boolean, string?)`.

## Operator

### `tools/lib/operator-brief.luau`

[Operator brief](operator.md#operator-brief). Types: `OperatorBrief.Item`, `OperatorBrief.Source`, `OperatorBrief.Branch`, `OperatorBrief.Host`, `OperatorBrief.Lanes`, `OperatorBrief.Tiers`, `OperatorBrief.Route`, `OperatorBrief.Live`, `OperatorBrief.Release`, `OperatorBrief.Cadence`.

- `OperatorBrief.compose(sources, idle, limit) -> string`, `OperatorBrief.branches(lanes, host) -> { Branch }`, `OperatorBrief.lanes(lanes, host, branches) -> { Item }`, `OperatorBrief.landings(lanes, host, branches) -> { Item }`.
- `OperatorBrief.routing(routes) -> string`, `OperatorBrief.release(release) -> { Item }`, `OperatorBrief.alert(release, now) -> string?`, `OperatorBrief.velocity(label, tally, previous?) -> string`, `OperatorBrief.cadence(cadence) -> { Item }`, `OperatorBrief.prepend(brief, next) -> string`.

### `tools/lib/operator-process.luau`

[Operator process](operator.md#operator-process). Types: `Process.Entry`, `Process.Seat`, `Process.Gate`, `Process.Judge`, `Process.Stamp`, `Process.Budget`, `Process.Size`, `Process.Unlanded`, `Process.Layer`, `Process.Release`, `Process.Blocker`.

- `Process.entry(bytes, release) -> Entry?`, `Process.recordEntry(bytes, release, entry, size) -> string`, `Process.entered(entry, release, seat) -> { Item }`, `Process.gate(files, gate) -> { Item }`, `Process.lastRun(scoreboard) -> (string?, string?)`, `Process.judge(judge) -> { Item }`.
- `Process.simplify(size) -> { Item }`, `Process.budget(ledger, now, budget) -> { Item }`, `Process.finishFirst(unread, unlanded, now, maxAge, review, finish) -> { Item }`, `Process.requireFinished(blockers)`.
- `Process.mission(rows, runningLayers, target, move) -> { Item }`, `Process.releaseShare(releases, day, visible, target, move) -> { Item }`, `Process.ownerWaits(checklist) -> { Item }`, `Process.escalate(blockers, now, afterSeconds, move) -> { Item }`.

### `tools/lib/branch-age.luau`

[Branch age](operator.md#branch-age). Types: `BranchAge.Run`, `BranchAge.Refs`, `BranchAge.Limits`, `BranchAge.Entry`, `BranchAge.Checkout`, `BranchAge.Item`.

- `BranchAge.created(run, refs, name) -> number?`, `BranchAge.read(run, refs) -> { Entry }`, `BranchAge.checkouts(run, refs) -> { Checkout }`, `BranchAge.items(entries, now, limits) -> { Item }`, `BranchAge.checkoutItems(checkouts, limits) -> { Item }`, `BranchAge.stale(entries, now, limits) -> { string }`.

### `tools/lib/stall-state.luau`

[Stall evidence](operator.md#stall-evidence). Types: `StallState.Record`, `StallState.Worker`, `StallState.WatchPolicy`, `StallState.Finding`, `StallState.ReapResult`, `StallState.Process`, `StallState.OrphanPolicy`, `StallState.OrphanResult`.

- `StallState.LSOF`, `StallState.PS`, `StallState.channelRows(lsof) -> { string }`, `StallState.summary(lsof) -> string`, `StallState.records(pid, run) -> { Record }`.
- `StallState.detect(workers, now, policy, alive?) -> { Finding }`, `StallState.reap(workers, now, policy, alive?, cleanup) -> ReapResult`.
- `StallState.CENSUS`, `StallState.elapsed(value) -> number?`, `StallState.census(output) -> { Process }`, `StallState.orphans(processes, policy) -> { Process }`, `StallState.reapOrphans(policy, run, signal) -> OrphanResult?`: Find and end [orphaned daemons](operator.md#idle-memory-and-orphaned-daemons).

### `tools/lib/status-feed.luau`

[Status feed](operator.md#status-feed). Types: `StatusFeed.Acceptance`, `StatusFeed.Landing`, `StatusFeed.Snapshot`, `StatusFeed.Event`, `StatusFeed.Sink`, `StatusFeed.Delivery`.

- `StatusFeed.formatText(snapshot, now?) -> string`: Renders a concise plain-text status report from acceptance, landing, host pressure, stalls, blockers and owner waits.
- `StatusFeed.formatJson(snapshot) -> string`: Serializes a status snapshot as structured JSON for dashboards or panels.
- `StatusFeed.payload(event, format?) -> string`: Encodes a milestone or blocker event as `"json"` or chat `"webhook"` JSON.
- `StatusFeed.publish(event, urls, sink, format?) -> Delivery`: Delivers an encoded event through an injected sink without throwing on failed URLs.

## Packages

### `tools/lib/package-skills.luau`

[Package skills](packages.md#package-skills).

- `PackageSkills.sync(host, write, lock, store, check) -> { string }`, `PackageSkills.prompt(host, root) -> string?`.

### `tools/lib/package-notices.luau`

[Package notices](packages.md#package-notices).

- `PackageNotices.render(host, lock, store) -> string`, `PackageNotices.checkProject(lock, project, file, output, mirror?)`.
