# Release, Roblox, operator and package modules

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
