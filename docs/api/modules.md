# Module reference

This page lists every export of the host modules, one module at a time, and [points to the page](#modules-documented-on-topical-pages) that documents each other packaged module. The topical pages explain how the modules fit together: [product kit](product-kit.md), [landing](landing.md), [lanes](lanes.md), [release](release.md), [Roblox](roblox.md), [operator](operator.md), [checks](checks.md) and [packages](packages.md). Each heading below is a path, and a product loads that module with `require("@execute/<path>")` without the `.luau` suffix.

The names used here, such as `LandQueue`, are labels for this reference. A product may bind a module to any local name.

## Modules documented on topical pages

These packaged modules have a full entry for every export on their topical page and are not repeated here.

| Module | Name used | Page |
| --- | --- | --- |
| `extensions/luau/attribute-access.luau` | `AttributeAccess` | [Attribute access](checks.md#attribute-access) |
| `extensions/luau/call-scanner.luau` | `CallScanner` | [Call scanner](checks.md#call-scanner) |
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

A product normally calls a small set of entry points and lets them call the rest.

| Area | Entry points |
| --- | --- |
| Product kit | `ProductScaffold.plan`, `ProductLint.audit`, `ProductSeat.sources`, `ChecklistHost.burndown` and `ChecklistHost.features` |
| Lanes | `LaneOperations.run` with `LaneOperations.host` |
| Landing | `Landing.command`, with `LandHost.new` to build its command host |
| Release | `PlaceTransaction.new`, `Promotion.sequence`, `Promotion.supervise`, `ReleaseJournal.record` and `OpsRetention.run` |
| Operator | `OperatorBrief.compose` fed by `ProductSeat.sources` |
| Checks | `Runner.check` and the function `CheckResult(name, findings)` |

Every other module on this page is a building block that those entry points call. `LandLock`, `LandConflicts`, `LandFailure`, `OpsFiles`, `LaneProcess`, `LaneMarkers` and `MarkdownDestination` are examples. A building block is stable only as far as its rows here describe it. Prefer an entry point when one covers the need.

Functions report a refusal in one of two ways, and each row says which. Some return a reason string or nil. Others throw, and the row quotes the message.

## Product kit

### `tools/lib/product-scaffold.luau`

Plans the files of a new product. Referred to as `ProductScaffold`. See [product kit](product-kit.md#product-kit).

| Export | What it does |
| --- | --- |
| `ProductScaffold.plan(rev, read, ecosystem?) -> { File }` | Returns the files to write, built from the templates that `read(path)` returns. It throws `use --execute=<release tag or full commit>` for another kind of `rev`. A true `ecosystem` also adds the library pins and aliases from the pins file, the Rojo project, the starter sources, proof and asset files, their policy lines and a route to `docs/PLACE.md`, and swaps in the ecosystem lint configuration. |
| `ProductScaffold.write(files, host) -> { string }` | Writes each file that does not exist yet and returns the paths it kept untouched. |

Types: `ProductScaffold.File` is `{ path, text }`. `ProductScaffold.Host` is `{ exists, write }`.

### `tools/lib/product-lint.luau`

Audits a product's package pins, aliases and lint rules. Referred to as `ProductLint`. See [product checks](product-kit.md#product-checks).

| Export | What it does |
| --- | --- |
| `ProductLint.aliases(source) -> { [string]: string }` | Parses Luau configuration source and returns its `aliases` entries that have string values. |
| `ProductLint.imports(root, used)` | Walks a parsed block and marks in `used` each package that a `require` names, by alias or by `packages/<name>` path. |
| `ProductLint.installedMount(configured, name, revision) -> (string?, string?)` | Returns the alias target when it is `packages/<name>` or `.lpm/<name>@<revision>`. Otherwise it returns nil and a `.config.luau: bind @<name> ...` message. |
| `ProductLint.installedRules(mount, disk) -> { string }` | Returns the sorted lint rule files that the installed package ships. |
| `ProductLint.audit(pins, configured, used, registered, rules) -> { string }` | Returns sorted failure lines for a pin that is unbound, has an unregistered lint rule, or is never required. An empty list means the product passes. |
| `ProductLint.compare(current, limits) -> ({ string }, { string })` | Returns the keys whose count exceeds its limit, as messages, and the keys whose count fell below it. |
| `ProductLint.rojoRuntimePaths(projectSource) -> { string }` | Returns the sorted `$path` values of a Rojo project tree, without vendored paths. Invalid JSON gives an empty list. |
| `ProductLint.runtimeAliasAudit(files, read, roots) -> { string }` | Returns one failure per file and alias for an alias `require` in a file under a runtime root. `@self` and `@game` are allowed, and specifications and vendored files are skipped. |
| `ProductLint.runtimeFiles(files, roots) -> ({ string }, { string })` | Splits files into those under a Rojo runtime root and the rest, in input order. Specifications and vendored files always fall in the second list. |
| `ProductLint.definitions(lock, host) -> (string?, string?)` | Returns the lock's path once the file there has the locked SHA-256, fetching it through `host.fetch` when absent or different. Otherwise it returns nil with `could not fetch <url> to <path>` or the digest mismatch. |
| `ProductLint.duplicates(lock) -> { string }` | Returns one sorted failure line for each package that a lock text resolves at more than one revision, naming the revisions. |

Types: `ProductLint.Entry` is `{ name, type }`. `ProductLint.Disk` is `{ exists, listDirectory }`. `ProductLint.DefinitionsLock` is `{ url, sha256, path }`. `ProductLint.DefinitionsHost` is `{ exists, read, sha256, fetch }`.

### `tools/lib/product-seat.luau`

Builds the standard brief sources of a product. Referred to as `ProductSeat`. See [product seat](product-kit.md#product-seat).

| Export | What it does |
| --- | --- |
| `ProductSeat.sources(lanes, host, inbox?) -> { Source }` | Returns the sources `Reports`, `Landings`, `Lanes`, `Owner` and `Acceptance` in that order. `Dispatch` comes first when the host has `mode`. `Supervisor` follows `Owner` when `inbox` is given, and `Features` comes last when the host has `features`. |

Type: `ProductSeat.Host` is `{ brief, reports, read, mode?, features? }`. Its `read(path)` returns the text of a product file and may throw.

### `tools/lib/checklist.luau`

Parses the acceptance ledger and the feature map. Referred to as `Checklist`. See [acceptance checks](product-kit.md#acceptance-and-scenario-checks) and [feature map](product-kit.md#feature-map).

| Export | What it does |
| --- | --- |
| `Checklist.STATUSES` | The frozen list `pass`, `source-pass`, `partial`, `fail` and `unmeasured`. |
| `Checklist.FEATURE_COLUMNS` | The default feature columns: an ID pattern, `Acceptance rows`, `Covering check` and the path column `Main source`. |
| `Checklist.status(text) -> string` | Returns the status that the text starts with, or `other`. |
| `Checklist.files(entry, read?) -> { File }` | Returns the entry itself when it holds a table or no reader is given. Otherwise it returns the linked ledger files. It throws `<path>:<line>: links to ...` for a link that does not resolve or has no table. |
| `Checklist.ledger(source) -> { Row }` | Parses and validates the five-column ledger. It throws `<path>:<line>: <fact>` for the first malformed row, and when there are no rows. |
| `Checklist.rows(text, idPattern, path?) -> { Row }` | Reads table rows whose first cell matches the pattern, without validating them. A path adds `file` and `line` to each row. A passing row whose status cell also names a failure or a gap has `mixed` set, and so does one whose first word claims a pass in another form, such as `passed` or a lone ✅. |
| `Checklist.citations(cell) -> ({ string }, boolean)` | Returns the names a scenario cell cites before any `new:` marker, and whether it has that marker. |
| `Checklist.evaluators(files, registrations) -> Known` | Maps each name that the registrations define to its file, line and runner. A definition that a runner reaches wins over one that nothing runs. |
| `Checklist.pins(rows, known, baseline) -> Pins` | Checks that [each cited name runs](product-kit.md#pinning-rows-to-checks-that-run) and that no more than `baseline` rows are unpinned. It throws for a baseline that is not a nonnegative whole number. |
| `Checklist.pinLine(label, pins) -> string` | Formats the unpinned count, the baseline and the finding count. |
| `Checklist.tally(rows) -> Tally` | Counts rows per status and rows without a scenario. |
| `Checklist.line(label, tally) -> string` | Formats one burn-down line for a tally. |
| `Checklist.lines(label, rows) -> { string }` | Returns one line per ledger file when there are several, then the total line. |
| `Checklist.featureMap(ledgers, files, exists, columns?) -> FeatureMap` | Cross-checks feature rows against ledger IDs, links and source paths, and returns the findings. |
| `Checklist.featureLine(label, map) -> string` | Formats the feature count, the count without a covering check, and the finding count. |

Types: `Checklist.Row` is `{ id, status, scenario, unscripted, file?, line?, mixed? }`. `Checklist.Tally` is `{ rows, counts, unscripted }`. `Checklist.File` is `{ path, text }`. `Checklist.Index` adds `read` to a file. `Checklist.FeatureColumns` is `{ id, acceptance, check, paths }`. `Checklist.Finding` is `{ path, line, fact }`. `Checklist.FeatureMap` is `{ features, unscripted, findings }`. `Checklist.Registration` is `{ files, calls?, names?, runner?, reached? }`. `Checklist.Evaluator` is `{ path, line, runner? }`, and `Checklist.Known` maps a name to one. `Checklist.Pins` is `{ rows, unpinned, baseline, findings }`.

### `tools/lib/checklist-host.luau`

Runs the checklist parsers against the filesystem and prints the result. Referred to as `ChecklistHost`.

| Export | What it does |
| --- | --- |
| `ChecklistHost.burndown(ledger, rerun) -> number` | Prints the burn-down lines and returns 0. For a malformed ledger it prints the problem and the rerun command, and returns 1. |
| `ChecklistHost.featureMap(root, ledger, paths, columns?) -> FeatureMap` | Reads the ledger and the feature files under `root`. A path ending in `/` means every Markdown file in that directory. A missing file becomes a `does not exist` finding. |
| `ChecklistHost.evaluators(root, registrations) -> Known` | Reads the files Git tracks or would add under `root` and returns `Checklist.evaluators` of those a registration selects. |
| `ChecklistHost.pins(root, policy, write, rerun) -> number` | Prints each pin finding and the count line. It returns 1 with a rerun hint when there are findings or an input cannot be read, otherwise 0. With `write`, a clean run records a lower count in the baseline file. |
| `ChecklistHost.features(ledger, paths, columns, rerun) -> number` | Prints each finding and the feature line. It returns 1 with a rerun hint when there are findings or the ledger cannot be read, otherwise 0. |

Type: `ChecklistHost.PinPolicy` is `{ ledger, idPattern?, registrations, baseline }`, with paths relative to the root.

### `tools/lib/land-evidence.luau`

Checks that a lane report names the evidence its changes need. Referred to as `Evidence`. See [landing evidence](product-kit.md#landing-evidence).

| Export | What it does |
| --- | --- |
| `Evidence.problem(policy, report, paths, changes, files, folder, lane?) -> string?` | Returns the first evidence problem of a report for the changed paths, or nil. It throws `name the lane to apply refusedLanes` when the policy refuses lanes and none is given. |
| `Evidence.report(policy, run, disk) -> function` | Returns a `(repo, lane) -> string?` reader that fits the `report` field of the landing policy. It asserts `set at least one evidence device` when the policy lists none. The reader returns the report text, and throws the refusal as a plain string when the report is missing or malformed or the lane's diff lacks required evidence. |

Types: `Evidence.Policy` holds the report and evidence folders, the path patterns, the required devices and the review words. `Evidence.Waivers` is `{ allow?, toolingExclude?, textLiterals?, refusedLanes? }`, and `Evidence.Waiver` is `tooling-only` or `text-only`. `Evidence.Entry` is `{ name, type }`. `Evidence.Disk` names the five filesystem functions the reader uses.

### `tools/lib/cli-harnesses.luau`

Describes command-line helpers that a lane can be dispatched to. Referred to as `CliHarnesses`. The harness shape is the one `LaneOperations.Harness` names.

| Export | What it does |
| --- | --- |
| `CliHarnesses.LIMITS` | Frozen list of lowercase patterns that mark a usage limit in helper output, such as `rate limit` and `429`. |
| `CliHarnesses.ANTIGRAVITY_LIMITS` | The same kind of list for the `antigravity` builder, with `resource_exhausted` among its patterns. |
| `CliHarnesses.IGNORED` | Frozen list of patterns for output lines that the limit detection skips. |
| `CliHarnesses.codex(options) -> Harness` | Builds a harness with engine `codex`. The helper reads the prompt on standard input and writes its last message beside the report. |
| `CliHarnesses.claude(options) -> Harness` | Builds a harness with engine `claude-cli` and default command `claude`. The report is the helper's standard output. |
| `CliHarnesses.antigravity(options) -> Harness` | Builds a harness with default engine `antigravity-cli` and default command `agy`. It passes the prompt with `--print`, and joins the effort to the model name when `effortInModel` is set. |

Each builder sets `exhaustedUntil` from the lane quota function with `retrySeconds`, which defaults to 3600.

Types: `CliHarnesses.Models` is `{ heavy, medium, light }`. `CliHarnesses.Efforts` has the same keys, all optional. `CliHarnesses.Options` is `{ engine?, effortInModel?, command?, models, efforts?, worktree?, retrySeconds? }`. `CliHarnesses.Harness` is `{ engine, command?, models, efforts?, args, reportOnStdout, promptFlag?, exhaustedUntil }`.

### `tools/lib/antigravity-harness.luau`

Drives one helper conversation through a local language server. Referred to as `AntigravityHarness`. The packaged `tools/antigravity-helper.luau` command uses it.

| Export | What it does |
| --- | --- |
| `AntigravityHarness.MODELS` | Frozen default model names for the `heavy`, `medium` and `light` tiers. |
| `AntigravityHarness.EXHAUSTED` | The text `antigravity quota exhausted`, which starts a quota refusal and which the harness watches for. |
| `AntigravityHarness.fileUri(path) -> string` | Returns a percent-encoded `file://` address. It throws for a path that is not absolute. |
| `AntigravityHarness.call(connection, method, body) -> (object?, string?)` | Posts one JSON request. Returns the decoded object, or nil and a message with the token redacted. |
| `AntigravityHarness.connect(home, deps) -> (Connection?, string?)` | Finds a running server from its hub files under `home` and loads its model catalog. Returns nil and the reasons when none answers. |
| `AntigravityHarness.resolveModel(catalog, name) -> (string?, string?)` | Maps `flash_lite`, `flash`, `pro` or a catalog ID to a model enum. Returns nil with the exhausted text when quota is zero, or with the offered IDs when the name is unknown. |
| `AntigravityHarness.step(value) -> Step` | Reduces one decoded conversation step to its kind, status, response text and whether it made tool calls. |
| `AntigravityHarness.verdict(steps, runState, helpers) -> (Outcome?, string)` | Returns `done` with the final message, `blocked`, `failed` with a reason, or nil while the conversation or its subagents still run. |
| `AntigravityHarness.start(connection, request) -> (string?, string?)` | Starts a conversation bound to the workspaces, titles it and sends the prompt. Returns the conversation ID, or nil and the problem. |
| `AntigravityHarness.cancel(connection, conversation) -> string?` | Cancels the running invocation and returns a problem or nil. |
| `AntigravityHarness.wait(connection, conversation, request, deps) -> Result` | Polls until the conversation settles. It returns outcome `failed` after five unanswered polls, and `timeout` after cancelling at the deadline. |
| `AntigravityHarness.parseArgs(args) -> (Request?, string?, string?)` | Parses the helper command line into a request and a report path. On a bad argument it returns nil, nil and a usage or option message. |
| `AntigravityHarness.harness(options) -> Harness` | Builds a harness with engine `antigravity` that runs `options.script` under `lute`. |

| Type | Meaning |
| --- | --- |
| `AntigravityHarness.Post` | `(url, headers, body) -> (status, text)`. |
| `AntigravityHarness.Deps` | `{ readFile, listDirectory, post, now, sleep }`. |
| `AntigravityHarness.Connection` | `{ address, token, post, catalog }`. |
| `AntigravityHarness.Outcome` | One of `done`, `blocked`, `failed` and `timeout`. |
| `AntigravityHarness.Step` | `{ kind, status, response?, calls }`. |
| `AntigravityHarness.Request` | `{ workspaces, prompt, model, title, timeout?, poll }`. |
| `AntigravityHarness.Result` | `{ conversation, outcome, report }`. |
| `AntigravityHarness.Models` | One model name per tier: `heavy`, `medium` and `light`. |
| `AntigravityHarness.Efforts` | One optional effort per tier. |
| `AntigravityHarness.Harness` | The harness shape shared with the command-line builders. |
| `AntigravityHarness.HarnessOptions` | `{ script, command?, models?, extra? }`. |

## Checks

### `tools/lib/check-result.luau`

Ends a check command. The module returns one function, referred to as `CheckResult`.

| Export | What it does |
| --- | --- |
| `CheckResult(name, findings)` | Prints every finding. With one or more findings it exits the process with code 1. With none it prints `<name>: ok` and returns. |

### `tools/lib/command-result.luau`

Turns the result of a command into one verdict. Referred to as `CommandResult`.
Lute reports exit code 0 for a command that a signal ended. It also reports `ok` for a command that reached its time limit and then exited 0. No single field of a result proves a pass, so every module of Execute asks this one.

| Export | What it does |
| --- | --- |
| `CommandResult.code(result) -> number` | Returns 124 for a timeout, 128 plus the number for a signal, and otherwise the exit code. A signal without a number gives 128, and a result whose `ok` is false never gives 0. |
| `CommandResult.passed(result) -> boolean` | True only when that code is 0. |
| `CommandResult.timedOut(result) -> boolean` | True only when that code is 124. |
| `CommandResult.interruption(result) -> string?` | Returns `timed out`, `ended by signal <n>`, or nil when the command ended by itself. |
| `CommandResult.settle(result) -> result` | Returns a copy whose `exitcode` and `ok` agree with the verdict. Use it where a result leaves your own runner. |

The gate's `command-results` check rejects any other read of `ok`, `exitcode`, `signal` or `timedOut` by name or by index. It cannot see `rawget`, a loop over the fields or a result that nobody reads, so ask for the verdict before you use `stdout`.

Type: `CommandResult.Ended` is `{ exitcode, ok?, signal?, timedOut? }`, which `process.run` returns.
Pass the whole result through your own runner, not only `exitcode`, `stdout` and `stderr`.

### `tools/lib/check-runner.luau`

Runs a check with pass reuse and one retry under load. Referred to as `Runner`. See [sharing checks](landing.md#sharing-checks-across-worktrees).

| Export | What it does |
| --- | --- |
| `Runner.host(root, runtime, capture, fresh?) -> Cache` | Builds a file-backed cache that keeps passes for two days. It throws unless `root` is absolute and `runtime` is not empty. |
| `Runner.plan(cache, cwd, names) -> table` | Returns `tree`, `hits`, `pending` and `passed(completed)`. With a nil cache or a changed checkout every name is pending. `passed` records only while the tree is still the planned one. |
| `Runner.run(options) -> Result` | Runs `options.run` and logs load at start and at failure. Under high load it retries a retryable failure once, inside `options.alone` when given. A timeout or a signal is returned with the exit code that [`CommandResult.code`](#toolslibcommand-resultluau) gives it. |
| `Runner.check(options, cache, cwd, name, expectedTree?) -> (Result, boolean)` | Returns an empty passing result and true on a cache hit. Otherwise it runs the check, records a pass when the exit code is 0, and returns false. It throws `checkout does not match the requested tree` on a tree mismatch. |
| `Runner.detail(result) -> string` | Joins standard output and standard error, with `timed out` or `ended by signal <n>` first when that ended the command. |
| `Runner.retryable(result) -> boolean` | True only for a timeout or a typechecker limit with no named failing case and no other failure line. |

Types: `Runner.Result` is `{ exitcode, stdout, stderr, ok?, timedOut?, signal? }`. `Runner.Alone` is `(work) -> Result`. `Runner.Options` is `{ label, log, load?, run, alone?, retry? }`. `Runner.Cache` is `{ records, git, runtime, fresh? }`.

### `tools/lib/host-load.luau`

Samples the machine's load average. Referred to as `HostLoad`.

| Export | What it does |
| --- | --- |
| `HostLoad.probe(capture) -> Probe` | Returns a probe that runs `getconf _NPROCESSORS_ONLN` and `uptime` through `capture`. The probe returns nil when either fails or cannot be parsed. |
| `HostLoad.system` | The probe built on the standard process runner. |
| `HostLoad.high(sample) -> boolean` | True when the one-minute average is over the core count. A nil sample is not high. |
| `HostLoad.describe(sample) -> string` | Returns `load <average> on <cores> cores`, or `load unknown` for nil. |

Types: `HostLoad.Sample` is `{ average, cores }`. `HostLoad.Probe` is `() -> Sample?`.

### `tools/lib/markdown-destination.luau`

Resolves one Markdown link destination. Referred to as `MarkdownDestination`. The packaged link check uses it.

| Export | What it does |
| --- | --- |
| `MarkdownDestination.check(source, raw, cache, available) -> string?` | Returns nil for an external address and for a directory link without a fragment. Otherwise it returns the repository-relative file. It throws for a missing path, a path that escapes the repository, an anchor in a non-Markdown file, or a missing anchor. |
| `MarkdownDestination.dirname(path) -> string` | Returns the path before the last slash, or an empty string. |

### `tools/lib/row-merge.luau`

Merges Markdown table rows by their first cell. Referred to as `RowMerge`. See [row merge driver](checks.md#row-merge-driver).

| Export | What it does |
| --- | --- |
| `RowMerge.merge(base, ours, theirs, threeWay) -> Result` | Resolves each conflicting hunk made only of keyed rows, and leaves other hunks as conflicts with markers. |

Types: `RowMerge.Result` is `{ text, conflicts }`. `RowMerge.ThreeWay` is `(base, ours, theirs, width) -> string` and returns diff3-style output at that marker width.

### `extensions/luau/pass-records.luau`

Records that a check group passed on one tree. Referred to as `PassRecords`. See [check reuse](checks.md#check-reuse).

| Export | What it does |
| --- | --- |
| `PassRecords.name(kind, value) -> string` | Returns `value` when it is a plain name of letters, digits, `_`, `.` and `-`. It throws `invalid <kind> name: <value>` otherwise. |
| `PassRecords.key(git, fresh) -> string?` | Returns the tree ID of a clean checkout. Returns nil when `fresh` is true, the checkout has changes, or Git fails. |
| `PassRecords.hit(records, key, group, runtime) -> boolean` | True when the stored record for that tree and group equals `runtime`. It throws for a key that is not hexadecimal. |
| `PassRecords.record(records, key, group, runtime)` | Stores `runtime` as the record for that tree and group. |
| `PassRecords.sealed(proof) -> string` | Returns the text to store for a pass, which starts with the rule that decides a pass. Every store of Execute writes and compares that text, so a pass recorded under an older rule never counts. |
| `PassRecords.prune(records, now)` | Removes tree directories under the root that are older than `keepSeconds`. |

Types: `PassRecords.Git` is `(args) -> (boolean, string)`. `PassRecords.Listed` is `{ name, directory, modified }`. `PassRecords.Store` is `{ read, write, list, remove }`. `PassRecords.Records` is `{ store, root, keepSeconds }`.

### `extensions/luau/unit-reuse.luau`

Reuses one unit of a group after the tree changed. Referred to as `UnitReuse`. See [check reuse](checks.md#check-reuse).

| Export | What it does |
| --- | --- |
| `UnitReuse.STALE` | The cause text `a generated input or the runtime`, used when records exist but none matches the stamp. |
| `UnitReuse.commit(git, fresh, runtime?) -> string?` | Returns the head commit of a clean checkout at its top level. Returns nil when `fresh` is true, the runtime is empty, the checkout has changes, or Git fails. |
| `UnitReuse.kind(top, probe) -> Kind` | Returns a caching lookup that calls `probe(path)` only for paths under the listed top-level names. |
| `UnitReuse.literals(text) -> { string }` | Returns the distinct quoted literals of a source text that can be paths, without a leading `./`. A literal with a `..` segment is dropped, and so are comments and the arguments of `require`. |
| `UnitReuse.tree(source, kind, tracked, vendored?) -> Tree` | Bundles those inputs with empty caches. |
| `UnitReuse.tracked(git) -> { [string]: boolean }?` | Returns the set of tracked files from `git ls-files -z`, or nil when Git fails. |
| `UnitReuse.hash(git, read, masks, inline) -> Hash` | Returns a function that hashes paths. Each mask in a text is replaced first. Text up to `inline` bytes is kept, longer text becomes its SHA-256, and a file that `read` cannot return gets its Git blob ID. |
| `UnitReuse.edges(file, tree) -> { string }` | Returns the paths that the file's requires probe and its links, cached per tree. |
| `UnitReuse.dependencies(entries, tree) -> Dependencies` | Collects the entries, everything they reach, the [paths they name](checks.md#check-reuse), and the untracked files among them. `open` says why the unit's inputs cannot be known. |
| `UnitReuse.cause(changed, dependencies) -> string?` | Returns the first changed path that the dependencies cover, or nil. |
| `UnitReuse.stamp(runtime, dependencies, hashes) -> string?` | Returns the fingerprint: the runtime, and a digest of the links, the aliases in use and each untracked file's hash. Returns nil when such a file has no hash. |
| `UnitReuse.recorded(records, group, unit, stamp) -> ({ string }, boolean)` | Returns the recorded commits whose stamp matches, newest first, and whether the unit has any record. |
| `UnitReuse.record(records, group, unit, commit, stamp, now)` | Stores the stamp under the commit. It then removes older records beyond `keep` or older than `keepSeconds`. |
| `UnitReuse.plan(lookup) -> Plan` | Returns `skips`, `causes` and `stamps` keyed by row index. Rows that share a fixture are skipped only when all of them can be. |

| Type | Meaning |
| --- | --- |
| `UnitReuse.Git` | The Git runner type of pass records. |
| `UnitReuse.Store` | The store type of pass records. |
| `UnitReuse.Records` | `{ store, root, keep, keepSeconds }`. |
| `UnitReuse.Kind` | `(path) -> string?`, returning `file`, `dir` or nil. |
| `UnitReuse.Hash` | `(paths) -> { [string]: string }`. |
| `UnitReuse.Row` | `{ unit, entries, fixture? }`. |
| `UnitReuse.Named` | `{ files, directories, absent?, built? }`: the paths that one file names. `absent` holds the ones without a file, and `built` the patterns of paths with a literal directory. |
| `UnitReuse.Vendored` | `{ prefix, pins }`. |
| `UnitReuse.Tree` | The checkout description that `tree` returns. |
| `UnitReuse.Dependencies` | `{ paths, directories, generated, named?, links?, open? }`. |
| `UnitReuse.Lookup` | The argument of `plan`. |
| `UnitReuse.Plan` | `{ skips, causes, stamps }`. |

### `extensions/luau/config-source.luau`

Builds a source for impacted groups from a project's `.config.luau`. Referred to as `ConfigSource`. See [check reuse](checks.md#check-reuse).

| Export | What it does |
| --- | --- |
| `ConfigSource.aliases(text) -> { [string]: string }` | Parses the `aliases` table of the configuration text and drops values that start with `~`. Text without that table gives an empty map. |
| `ConfigSource.new(read) -> Source` | Returns `{ read, aliases }`. Its `read` calls the given reader at most once per path and remembers missing paths. |

### Types of other check modules

The functions of these modules have their own entries in the [source check reference](checks.md).

| Type | Meaning |
| --- | --- |
| `ImpactedGroups.Group` | `{ name, entries, reads? }`. |
| `ImpactedGroups.Source` | `{ read, aliases }`. |
| `AttributeAccess.Policy` | `{ stringLimit, boundedCalls, protectedReceivers, protectedNames, excludedPaths }`. |
| `AttributeAccess.Hit` | `{ path, line, rule, snippet }`, one finding. |
| `AttributeAccess.Entry` | `{ path, snippet, reason }`, one exemption. |
| `AttributeAccess.Carried` | `{ names, constants }`, the constants resolved across files. |

### `tools/lib/repin.luau`

Plans and applies a pin change as text edits. Referred to as `Repin`. The [repin command](../UPGRADING.md#repin) is its caller.

| Export | What it does |
| --- | --- |
| `Repin.pins(manifest) -> Pins` | Reads each `name = { source = ..., rev = ... }` entry of a manifest, on one line or several, into `{ source, rev }` by name. |
| `Repin.plan(manifest, requested) -> ({ Change }?, string?)` | Returns the changes that move each requested name to its revision, sorted by name, without those already current. It refuses `pkg.luau pins no <name>: add the dependency first` and `<name>=<rev> is not a release tag or a full commit`. |
| `Repin.rewrite(text, change, source?) -> (string, number)` | Rewrites the named entry's `rev`, the `commit` recorded beside it, every `<name>@<from>` mount and, given the source, its `/blob/<from>/` and `/tree/<from>/` links. It returns the text and the number of edits, and leaves a longer revision that only starts with `<from>` alone. It throws `<name> records the commit of <from>, and <to> did not resolve to one` when an entry records a commit and the change names a tag without `commit`. |
| `Repin.latest(listing) -> string?` | Returns the highest `v<major>.<minor>.<patch>` tag in `git ls-remote --tags` output, or nil when it lists none. |
| `Repin.valid(rev) -> boolean` | Says whether a revision is a release tag or a 40-character commit. |
| `Repin.declares(manifest) -> Pins` | Reads only the runtime `dependencies` block of a manifest, so a development dependency never leads another pin. |
| `Repin.latestFor(current, listings, explicit) -> { [string]: string }` | Returns the explicit requests plus the latest tag for each listed name that is pinned to a tag. A pin on a full commit moves only when it is named. |
| `Repin.follow(current, requested, explicit, declared) -> ({ [string]: string }?, string?)` | Sets each pinned dependency that another pinned package declares to the declared revision. An explicit request that differs is refused as `<name>=<rev> conflicts with <leader> <rev>, which declares <name> <rev>`. Two leaders that disagree are refused as `<a> and <b> declare different revisions of <name> (<rev> and <rev>); pin releases that agree`. |
| `Repin.exists(source, rev, fetch) -> (string?, string?)` | Asks `fetch(source, ref)` for the manifest at a tag or commit and returns it. It returns nil with `<source> has no <rev>` when the remote lacks it, and never fetches an invalid revision. |
| `Repin.tagCommit(listing, tag) -> string?` | Returns the commit a tag names in `git ls-remote --tags` output, preferring the peeled entry of an annotated tag. |
| `Repin.audit(pin, listing, newest) -> (Audit?, string?)` | Compares a recorded pin with a tag listing. It reports the target tag and commit, whether the pin is `behind` the newest release when `newest` is set and the pin follows no other, and whether its own tag `moved` off the recorded commit. A missing tag returns nil with `<source> has no tag <tag>`. |

Types: `Repin.Pins` maps a name to `{ source, rev }`. `Repin.Change` is `{ name, from, to, commit? }`, where `commit` is the full commit that the tag `to` names. `Repin.Recorded` is `{ source, rev, commit, follows? }`. `Repin.Audit` is `{ rev, commit, behind, moved }`.

## Lanes

`tools/lib/lane-operations.luau` owns lane dispatch: the brief queue, slots, harnesses, status and the landing drain. The product kit's `tools/lanes.luau` calls it. The other modules in this section are the parts it is built from.

### `tools/lib/lane-operations.luau`

The `lanes` command of a product. Referred to as `LaneOperations`. See [dispatching capped lanes](lanes.md#dispatching-capped-lanes).

| Export | What it does |
| --- | --- |
| `LaneOperations.run(policy, action, repo, trees, deps, target?, note?)` | Runs one action and prints through `deps.print`. The actions are `mode`, `tick`, `preview`, `status`, `wait`, `read`, `prompt`, `admit`, `claim`, `close`, `continue` and `relane`. It throws for an invalid policy, a refused action, or a `tick.lock` that another tick or claim holds. |
| `LaneOperations.host(config) -> Deps` | Builds the dependencies for `run` on a POSIX machine from the harnesses, the peer policy and the landing command. |
| `LaneOperations.action(argv) -> (string, string?, string?)` | Parses a command line whose second word is the action into the action, target and note. `tick --dry-run` becomes `preview`. It throws the usage text for anything else. |
| `LaneOperations.dispatchMode(root, default?) -> string` | Reads `<root>/dispatch-mode`, then `default`, then `delegated`. It throws unless the mode is `solo`, `hands` or `delegated`. |
| `LaneOperations.model(models, tier) -> string` | Returns the model of the `light` or `medium` tier, and the heavy model for any other tier. |
| `LaneOperations.effort(efforts, tier, chosen?) -> string?` | Returns `chosen` when given, otherwise the effort of that tier, or nil without an efforts table. |
| `LaneOperations.secondaries(deps) -> { Harness }` | Returns `deps.secondaries`, or the single `deps.secondary` as a list. It throws when both are set. |
| `LaneOperations.classify(lane, now, capSeconds) -> Status` | Names what one observation shows. See [the status table](lanes.md#laneoperationsclassify). It throws `expected a positive time cap in seconds` for a cap that is not positive. |
| `LaneOperations.capRule(caps) -> string` | Returns the sentence that tells a brief author which `cap:` values the bounds allow. |
| `LaneOperations.capSeconds(caps, limit) -> number?` | Turns `<n>m` or `<n>h` into seconds when it lies within the bounds, and `none` into `caps.open`. Anything else is nil. |
| `LaneOperations.relaneName(name) -> string` | Returns the name for a replacement lane: `12-fix` becomes `12r-fix`, and a name without a leading number gets `-r` appended. |

| Type | Meaning |
| --- | --- |
| `LaneOperations.Policy` | The product's lane settings: state directory, resource header, slot counts, caps, trunk, branch prefix and the optional rules. |
| `LaneOperations.LandingPause` | `{ keep, spare? }`. See [pausing helpers](lanes.md#pausing-helpers-during-a-landing). |
| `LaneOperations.Caps` | `{ minimum, maximum, open? }` in seconds. |
| `LaneOperations.Deps` | Every host function that `run` calls. |
| `LaneOperations.HostConfig` | `{ primary, secondary?, secondaries?, memory?, resources?, peers, landCommand, idle?, executable, capture? }`. |
| `LaneOperations.Observation` | `{ startedAt, reported, alive }`, what `classify` reads. |
| `LaneOperations.Status` | `reported`, `running`, `exited without a report` or `over the cap`. |
| `LaneOperations.Harness` | A command-line helper: engine, command, models, efforts, `args`, `reportOnStdout`, `promptFlag?` and `exhaustedUntil`. |
| `LaneOperations.NativeHarness` | `{ engine, models, efforts?, native = true }`, the operator's own harness. |
| `LaneOperations.Models` | `{ heavy, medium, light }`. |
| `LaneOperations.Efforts` | An optional effort name for each of those three tiers. |
| `LaneOperations.Memory` | `{ availableBytes, swapFraction, hold? }`. |
| `LaneOperations.Idle` | `{ id, message }`, one idle helper to report. |
| `LaneOperations.ResourceProcess` | `{ pid, age, path? }`, one process that holds the named resource. |

### `extensions/luau/lane-hygiene.luau`

The hygiene pass of the lane tick. Referred to as `LaneHygiene`. See [lane hygiene](lanes.md#lane-hygiene) for its rules.

| Export | What it does |
| --- | --- |
| `LaneHygiene.run(config, host)` | Inventories worktrees and branches and removes each landed, idle lane worktree with its branch. It reports through `host.notify` with lines that start `REMOTE`, `STRAY`, `UNLANDED`, `DIRTY`, `HELD`, `NO_WORKTREE`, `WOULD REMOVE`, `REMOVED` or `HYGIENE ERROR`. It throws for a lanes directory that is not absolute or a missing trunk. |

Types: `LaneHygiene.Config` is `{ repo, trunk, lanesRoot, extraManagedRoots?, lanePath?, dryRun? }`. `LaneHygiene.Host` is `{ run, canonical, busy, now, notify }`.

### `tools/lib/lane-hygiene-host.luau`

The POSIX host for that pass. The module returns one function, referred to as `LaneHygieneHost`.

| Export | What it does |
| --- | --- |
| `LaneHygieneHost(config, active, notify)` | Runs the hygiene pass with real Git, `lsof` and `ps`. `active(name)` says whether a lane is live, and `notify(line)` receives each output line. It throws when the process census is incomplete, and removes its scratch repository either way. |

### `tools/lib/lane-peers.luau`

Finds helper and resource processes of other lanes and pauses them around a check. Referred to as `LanePeers`.

| Export | What it does |
| --- | --- |
| `LanePeers.source(policy, worktrees, self, list, cwd, inspect, signal, physicalRoot?) -> table` | Builds an inventory with `processes()`, `helpers()` and `pause(pid)` from injected process readers. A census throws `could not find landing process in peer census` when `self` is not listed. |
| `LanePeers.real(policy, worktrees) -> table` | Builds that inventory on the current user's real processes. |
| `LanePeers.withPaused(source, run) -> T` | Stops every peer, runs `run`, rescans for new peers every three seconds, then resumes them in reverse order. It throws the collected errors after resuming. |
| `LanePeers.SHIP_WINDOW` | The environment variable name `EXECUTE_CHECK_WINDOW`, which carries the window directory to a ship command. |
| `LanePeers.shipGuard(directory, run, acquireSeconds?) -> T` | Used inside a ship command: requests a pause, waits for it, runs `run`, and waits for the resume. It throws `landing did not confirm <marker>` after 300 seconds, or `acquireSeconds` for the pause. |
| `LanePeers.monitorShip(source, log, run) -> T` | Runs `run(directory)` and pauses peers each time the ship command requests a window. |

| Type | Meaning |
| --- | --- |
| `LanePeers.Policy` | `{ helpers, resources, excludeTree?, checkoutArgument?, workers? }`, the command patterns that identify peers. |
| `LanePeers.Source` | `{ pool?, processes, pause }`. |
| `LanePeers.Result` | The result type of the check runner. |
| `LanePeers.Commands` | `{ load?, run, releaseRunning, waitForPoll, detached? }`, the command host of a landing. |
| `LanePeers.Detached` | `{ state, current, start, finish, record }`, the detached release controls. |
| `LanePeers.Release` | `{ token, tip, log }`, one detached release. |

### `tools/lib/lane-reports.luau`

Tracks which lane reports the operator has read, and checks the report summary. Referred to as `LaneReports`. See [operator brief](operator.md#operator-brief).

| Export | What it does |
| --- | --- |
| `LaneReports.store(root) -> Store` | Returns a file-backed store over `<root>/reports` and `<root>/read`. |
| `LaneReports.unread(store) -> { string }` | Returns the sorted lanes whose nonempty report differs from its recorded digest. |
| `LaneReports.acknowledge(store, lane) -> string` | Records the digest and returns the report. It throws `invalid lane name` or `no report for <lane>`. |
| `LaneReports.SUMMARY` | The sentence that describes the required summary block, quoted in every summary problem. |
| `LaneReports.lastMessagePath(report) -> string` | Returns the report path with `.txt` replaced by `.last-message`. |
| `LaneReports.summary(report) -> { string }` | Returns the first eight lines of the report. |
| `LaneReports.summaryProblem(report) -> string?` | Returns nil for a valid summary block. Otherwise it returns what to fix: no report, a bad `Verdict:` line, or a missing, repeated or empty key line. |

Type: `LaneReports.Store` is `{ names, report, marker, record, digest }`.

### `tools/lib/lane-markers.luau`

Moves a lane's claim marker between directories. Referred to as `LaneMarkers`.

| Export | What it does |
| --- | --- |
| `LaneMarkers.move(from, to, lane) -> boolean` | Moves `<from>/<lane>.txt` to `to`. Returns false when the marker is missing or the destination has one. It throws `invalid lane name` for a name that is not plain. |
| `LaneMarkers.queued(directories, lane) -> boolean` | Moves the marker from `claimed` to `landing`. |
| `LaneMarkers.returned(directories, lane) -> boolean` | Moves the marker from `landing` back to `claimed`. |

Type: `LaneMarkers.Directories` is `{ claimed, landing }`.

### `tools/lib/lane-objectives.luau`

Supports perpetual lanes that write their own follow-up brief. Referred to as `LaneObjectives`.

| Export | What it does |
| --- | --- |
| `LaneObjectives.anchors(markdown) -> { [string]: boolean }` | Returns the set of `<a name="...">` anchors in the text. |
| `LaneObjectives.successor(name, taken) -> string` | Returns the next free numbered name: `fix` gives `fix-2`, and `fix-2` gives `fix-3`, skipping names that `taken` reports. |
| `LaneObjectives.instruction(objective, path, resource) -> string` | Returns the brief paragraph that tells a lane to write its follow-up brief to `path`. |
| `LaneObjectives.promote(next, queue, enqueued, taken, print)` | Moves each follow-up brief of an enqueued lane from `next` into `queue` under its successor name and prints one line per move. A missing `next` directory is not an error. |

### `tools/lib/lane-process.luau`

Small process and report probes. Referred to as `LaneProcess`.

| Export | What it does |
| --- | --- |
| `LaneProcess.parsePid(value) -> number` | Returns a positive whole process ID, and throws `expected a positive process ID` for other text. |
| `LaneProcess.alive(pid) -> boolean` | True when `ps` lists the process and it is not a zombie. It throws when `ps` fails for another reason. |
| `LaneProcess.reported(file) -> boolean` | True when the path exists and is a regular file. |
| `LaneProcess.tree(census, root) -> { Entry }` | Reads `ps -Aww -o pid=,ppid=,stat=,time=,command=` text and returns the root process and its descendants, each parent before its children. Ended processes are left out. Empty when the root is not listed. |
| `LaneProcess.processes(root, capture?) -> { Entry }` | Takes that census now and returns the tree of `root`. It throws when `ps` fails. `capture` replaces the process runner. |
| `LaneProcess.killTree(root)` | Stops the root and its descendants so none can start another, then kills them all. It throws for a process ID below 2. |

Type: `LaneProcess.Entry` is `{ pid, parent, stopped, cpu, command }`, where `stopped` marks a process that a signal suspended and `cpu` is the cumulative time as `ps` prints it.

### `tools/lib/lane-quota.luau`

Detects a usage limit in helper output. The module returns one function, referred to as `LaneQuota`.

| Export | What it does |
| --- | --- |
| `LaneQuota(signals, ignored, retrySeconds) -> function` | Returns `(tail, now) -> number?`. That function reads the last meaningful line of `tail` and returns nil unless it matches a signal. On a match it returns the printed reset time in epoch seconds, or `now + retrySeconds` when none is printed. A line about a disk quota never matches. |

### `tools/lib/lane-wait.luau`

Waits for lane state to change. The module returns one function, referred to as `LaneWait`.

| Export | What it does |
| --- | --- |
| `LaneWait(root, pause, emit, block?)` | Without `block`, it compares reports, follow-up briefs, continuations and landing results with `<root>/wait-snapshot.json`. It emits one line per change, saves the snapshot and returns, or pauses two seconds and looks again. With `block`, it starts from the current state and returns at the first new report, exit, release line or landing result, or at the timeout. |

Type: `LaneWait.Block` is `{ timeout?, release, identity, now }`.

## Landing

### `tools/lib/landing.luau`

The `land` command of a product. Referred to as `Landing`. See [reviewed landings](landing.md#reviewed-landings-on-a-posix-host) and [landing decisions](landing.md#landing-decisions).

| Export | What it does |
| --- | --- |
| `Landing.command(policy, home, args) -> (boolean, string)` | Dispatches `enqueue`, `hold`, `front`, `push`, `release-done` or a batch, where the second word of `args` is the action. It returns whether everything succeeded and the output lines. Bad arguments return false with the usage text, and a refused lane action returns false with `FAIL <lane>: <reason>`. A failed `release-done` returns false with the bare error text and no `FAIL` prefix. |
| `Landing.run(policy, home, entries, commands?, peers?, decided?) -> Outcome` | Lands one batch under the repository's landing lock and returns what landed and what failed. It throws `nothing to land` for an empty batch. |
| `Landing.push(policy, config, commands?) -> string` | Runs the check on the clean primary checkout and pushes its head to the trunk. Returns the pushed commit. It throws when the primary is off the trunk branch, has changes, or moved during the check. |
| `Landing.settle(policy, home, token, commands?) -> string` | Finishes a detached release under the landing lock and starts the pending one, if any. Returns `STALE <token>` for an unknown token, the hold text the detach policy gives or `RELEASED <token>` when nothing is pending, and otherwise the launched release's note or a `release held: ...` line. It throws `supply a detach policy` when the command host has none. |
| `Landing.strays(git, worktree) -> { string }` | Returns the sorted paths named `<file>-e` that sit beside a tracked `<file>`. |
| `Landing.USAGE` | The usage text that `command` returns for bad arguments. |

Types: `Landing.Entry`, `Landing.Outcome` and `Landing.Decision` are the types of the same names in the batch planner below. `Landing.LaneDiff` is `{ name, paths }`. `Landing.Policy` holds the required `config`, `lock`, `queue`, `commands` and `peers` functions and the optional cache, `checkName`, precheck, groups, suspects, progress, report, markers and Git reader. `checkName` labels the check step in the shared check cache.

### `tools/lib/land-queue.luau`

The durable landing queue. Referred to as `LandQueue`. See [reviewed landings](landing.md#reviewed-landings-on-a-posix-host).

| Export | What it does |
| --- | --- |
| `LandQueue.enqueue(dir, lane, reason?, now?) -> string` | Adds the lane and returns its entry file name. For a lane that already waits it replaces the reason and returns the existing entry. It throws `invalid lane name`, or `<lane> is landing now; ...` once its batch has started. |
| `LandQueue.withdraw(dir, lane) -> string?` | Removes a waiting entry and returns its reason. Returns nil when the queue or the entry is absent, and throws when the lane is landing now. |
| `LandQueue.hold(dir, lane) -> string` | Marks the entry to land alone and returns its ID. It throws `<lane> is not in the landing queue` otherwise. |
| `LandQueue.front(dir, lane) -> string` | Marks the entry to go ahead of ordinary entries, with the same return and failure. |
| `LandQueue.drain(dir, repo, land, log, identity?, tip?, restack?, maxBatch?, born?, clean?, now?)` | Records finished results, requeues or fails an interrupted batch, then hands the next batch to `land`. It runs under `drain.lock` and does nothing when the queue directory is missing. |
| `LandQueue.inspect(dir, identity) -> table` | Returns `entries` in sequence order, whether the batch leader is `alive`, and the latest failure per lane in `failed`. |
| `LandQueue.laneState(dir, lane) -> table` | Returns the booleans `waiting`, `running` and `landed` for one lane. |
| `LandQueue.waiting(dir) -> number` | Counts the entries that are not yet in a batch. |
| `LandQueue.held(dir) -> { [string]: boolean }` | Maps a lane to true when it is queued or its latest result failed, and to false when it landed. |
| `LandQueue.failed(dir) -> { [string]: boolean }` | Maps a lane to true when its latest result failed, and to false when it landed. |
| `LandQueue.enqueuedOrLanded(dir) -> { [string]: string }` | Maps each lane to `queued` or `landed`, where `landed` wins. |
| `LandQueue.conflicted(history, lane) -> boolean` | True when the results text holds a rebase-conflict failure for that lane. |
| `LandQueue.recent(dir) -> { string }` | Returns up to five lines `<lane> queued to landed: <minutes> min`, newest first. |

| Type | Meaning |
| --- | --- |
| `LandQueue.Request` | `{ name, reason? }`, one lane of a batch. |
| `LandQueue.Land` | `(repo, entries, logPath)`, returning either the result text of a finished batch or the process ID of a started one. |
| `LandQueue.Tip` | `(lane) -> string?`, the lane's current commit. |
| `LandQueue.Restack` | `(lane, reason?)`, called once after a lane's first rebase conflict. |
| `LandQueue.Born` | `(lane) -> number?`, when the lane's branch was created. |
| `LandQueue.Clean` | `(lane) -> string?`, nil when the lane's worktree is clean, otherwise the problem. |

### `tools/lib/land-host.luau`

The standard command host of a landing. Referred to as `LandHost`.

| Export | What it does |
| --- | --- |
| `LandHost.new(policy, config, injected?) -> Commands` | Returns the command host that `Landing.Policy` expects from its `commands` function. Its `run` resolves allowed rebase conflicts, pauses peers around the check, runs `beforePush`, and fast-forwards the primary before a release. A failed ship throws `ship failed ... (log <path>)`. |

Types: `LandHost.Policy` holds the conflict policy, `timeout`, `summary`, `releaseRunning`, `releaseLog` and the optional hooks. `LandHost.Detach` is `{ state, resume }` and enables detached releases. `LandHost.Deps` is `{ run, releaseRunning, interrupted, owner? }` for tests.

### `tools/lib/land-batch.luau`

The pure batch planner. The module returns one function, referred to as `LandBatch`. See [landing decisions](landing.md#landing-decisions).

| Export | What it does |
| --- | --- |
| `LandBatch(base, entries, steps) -> Outcome` | Applies the lanes in order, checks the combined tip and publishes each verified prefix. A failed check of several lanes is narrowed by suspects, then by halves. It does not throw for a step that throws: that lane is recorded in `failed`. |

Types: `LandBatch.Entry` is `{ name, reason? }`. `LandBatch.Decision` is `{ name, tip?, note?, failure? }`. `LandBatch.Steps` is `{ apply, check, publish, suspects?, decided?, progress? }`. `LandBatch.Outcome` is `{ tip, landed, failed, held?, tips, notes }`.

### `tools/lib/land-precheck.luau`

Screens lanes in parallel before a batch. The module returns one function, referred to as `LandPrecheck`.

| Export | What it does |
| --- | --- |
| `LandPrecheck(pool, names, check, fail)` | Runs `check(name, alone)` for every name at once, each under one priority slot of the pool. `alone(work)` trades that slot for all slots while `work` runs. A check that throws is passed to `fail(name, detail)`. It throws only when `fail` itself throws. |

### `tools/lib/land-lock.luau`

A directory lock owned by a process identity. Referred to as `LandLock`.

| Export | What it does |
| --- | --- |
| `LandLock.with(path, lane, work) -> T` | Takes the lock, polling with a growing delay of up to two seconds, runs `work` and releases the lock. An error from `work` is rethrown after the release. |
| `LandLock.owner(pid, identity?) -> string?` | Returns `<pid>.<start time>` for a live process, or nil for a missing or zombie one. |
| `LandLock.alive(marker, identity?) -> boolean` | True when the process that the marker names still has that start time. It throws `invalid lock owner: <marker>` for a malformed marker. |
| `LandLock.entries(path) -> { DirectoryEntry }` | Lists a lock directory, and returns an empty list when it does not exist. |
| `LandLock.occupied(path, identity?) -> boolean` | True when a live owner holds the lock. Markers of ended owners are removed on the way. |
| `LandLock.tryTake(staging, path, identity?) -> boolean` | Tries to move a prepared staging directory into place as the lock. Returns false when another owner has it. |

Type: `LandLock.Identity` is `(pid) -> string?`.

### `tools/lib/land-conflicts.luau`

Resolves the rebase conflicts that policy allows. Referred to as `LandConflicts`.

| Export | What it does |
| --- | --- |
| `LandConflicts.resolve(policy, cwd, run) -> boolean` | Keeps both sides of a conflict in the backlog file and removes a conflicted, ignored file under the evidence directory. Returns true when it resolved any path. It throws `rebase conflict in <path>` for every other path. |

Type: `LandConflicts.Policy` is `{ backlog?, evidenceDir? }`.

### `tools/lib/land-failure.luau`

Summarizes failing check output. Referred to as `LandFailure`.

| Export | What it does |
| --- | --- |
| `LandFailure.names(detail) -> { shards, cases }` | Returns the distinct failed shard names and failed case names found in the output. |
| `LandFailure.shards(detail) -> { { name, reason, cases } }` | Returns one record per `Shard <name> failed:` line with the cases printed before it. |
| `LandFailure.shardLines(detail) -> { string }` | Returns one `failed shard <name>: ...` line per record, naming up to four cases. |
| `LandFailure.summary(detail, log?) -> string` | Returns one line with the failed shards, up to four cases and the log path. Output without a named shard or case is flattened to one line instead. |
| `LandFailure.brief(detail) -> string` | Returns that summary without a log, cut to 400 characters. |
| `LandFailure.record(dir, lane, detail) -> string?` | Writes the detail to `<dir>/failures/<lane>-<time>.log` and returns the path, or nil when the write fails. |

### `tools/lib/ops-slots.luau`

Machine-wide slots for heavy checks. Referred to as `OpsSlots`. See [machine-wide check slots](landing.md#machine-wide-check-slots).

| Export | What it does |
| --- | --- |
| `OpsSlots.limit(value, default) -> number` | Parses a slot count, or returns `default` for nil. It throws `expected a positive check slot count` otherwise. |
| `OpsSlots.priority(trunk, releaseTrees, requested) -> boolean` | True when requested, when the primary checkout is on the trunk, or when the checkout lies under the release trees directory. |
| `OpsSlots.withRun(root, priority, limit, work, identity?, waitForSlot?) -> T` | Calls `work(reserve)` and returns its result. `reserve(name, first?, last?)` blocks until a slot is free and returns a ticket. It throws for a bad limit, worker name or slot range. |
| `OpsSlots.adopt(root, ticket, identity?)` | Makes the calling process the owner of a ticket that its parent reserved. |
| `OpsSlots.release(root, ticket)` | Frees the slot of a ticket. A slot that is already gone is not an error. |
| `OpsSlots.drainBeforePause(pool, pause, work) -> T` | Takes every slot with priority, calls `pause`, frees the slots and then runs `work`. |

Types: `OpsSlots.Reserve` is `(name, first?, last?) -> string`. `OpsSlots.Pool` is `{ directory, limit, identity? }`.

### `tools/lib/ops-files.luau`

File and process helpers shared by the operations modules. Referred to as `OpsFiles`.

| Export | What it does |
| --- | --- |
| `OpsFiles.sha256(body) -> string` | Returns the lowercase hexadecimal SHA-256 digest. |
| `OpsFiles.unique() -> string` | Returns `<pid>-<time>-<counter>`, unique within the process. |
| `OpsFiles.readFile(path) -> string?` | Returns the file text, or nil when the path does not exist. |
| `OpsFiles.writeFile(path, value)` | Writes through a temporary file and a rename, replacing any existing file. |
| `OpsFiles.stringFields(text) -> { [string]: string }` | Decodes a JSON object and keeps its string fields. It throws `invalid record` for another JSON value. |
| `OpsFiles.processState(pid, utc?) -> (string?, string?)` | Returns the start time and state of a live process. Returns two nils for a missing process. For a zombie the start time is nil and the state is still returned. It throws when `ps` fails. |

## Release

### `tools/lib/promotion.luau`

Moves one reviewed commit through ordered channels and supervises each stage. Referred to as `Promotion`. See [channel promotion](release.md#channel-promotion).

| Export | What it does |
| --- | --- |
| `Promotion.sequence(spec) -> Outcome` | Runs `stage(channel)` for each channel in order and returns `{ ok, lines }`. It stops with a held line for `clean_primary_source_required`, `sequence_source_changed`, `sequence_not_admitted` or `sequence_publication_unproven`. A stage that returns `ok = false` also stops it. |
| `Promotion.onRemote(source, remote, contains?) -> boolean` | True when the remote names the source, or when `contains(source, remote)` says the remote still holds it. |
| `Promotion.pinnedRemote(source, remote, contains?) -> function` | Wraps a remote reader. The wrapper returns the source while the remote is on it, the real remote otherwise, and passes a read problem through. |
| `Promotion.supervise(command, supervision) -> (Result, string?)` | Runs the stage command and watches its heartbeat file every two seconds. A silent phase has its process tree killed, and the stall text comes back as the second value, or `parent_lost` when `parentAlive` says so. A stop file or signal calls `interrupted` and exits the process with 143 or 130. |
| `Promotion.bounded(call, seconds, log?) -> (T?, string?)` | Returns the call's value, or nil with its error text or `bounded_timed_out:<seconds>s`. A call still waiting at the limit is cancelled. It throws unless `seconds` is above 0. |
| `Promotion.encodeBeat(beat) -> string` | Encodes a heartbeat as `<pid> <at> <budget> <phase>`. |
| `Promotion.decodeBeat(bytes) -> Beat?` | Decodes that line, and returns nil for nil or malformed bytes. |
| `Promotion.stalled(beat, now) -> string?` | Returns `phase="<phase>" silent for <n>s (limit <n>s)` once the beat is older than its budget, otherwise nil. |
| `Promotion.boundedRead(read, path, host) -> string?` | Calls `read(path)` and waits up to `stallSeconds` per attempt. It rethrows a read error, and throws `<label>_read_stalled: ...` after `attempts` silent attempts. |
| `Promotion.parallel(commands, run) -> { Result }` | Runs every command at once and returns results in command order. A runner that throws yields exit code 127 with the error in `stderr`. |
| `Promotion.staleCheckouts(listing, prefix, keep, modified) -> { string }` | Reads `git worktree list --porcelain` text. It returns checkouts under `prefix` named by a full commit, except `keep` and the most recently modified other one. |
| `Promotion.pruneCheckouts(host, prefix, keep) -> { string }` | Removes those stale checkouts through `host.remove` and returns the removed paths. It calls `host.prune` when any was removed, and does nothing unless `keep` is a full commit. |
| `Promotion.sourceEntries(output, count) -> { SourceEntry }?` | Splits `git cat-file --batch` output into `count` entries of kind `blob`, `missing` or `other`. Returns nil when the output is truncated or has trailing bytes. |
| `Promotion.resolveLfs(bytes, readObject, sha256) -> string` | Returns bytes that are not a Git LFS pointer unchanged. For a pointer it returns the local object, and throws when the pointer is malformed, the object is absent, or size or digest differ. |

| Type | Meaning |
| --- | --- |
| `Promotion.Result` | `{ exitcode, stdout, stderr, signal?, timedOut? }` of a command. |
| `Promotion.Outcome` | `{ ok, lines }` of a stage or a sequence. |
| `Promotion.Beat` | `{ pid, at, phase, budget }`, one heartbeat. |
| `Promotion.Sequence` | The `spec` of `sequence`: channels, source and the callbacks `commit`, `primary`, `dirty`, `head`, `remote`, `stage`, `published`, `held`, `log`, plus optional `contains` and `admit`. |
| `Promotion.Supervision` | `stopPath`, `beatPath`, `budget`, `env`, `timeout?`, `terminate`, `run`, `killTree`, `interrupted`, and the optional `pidPath`, `parentAlive`, `onStall` and `capture`. |
| `Promotion.ReadHost` | `label`, `clock`, `wait`, `log`, `stallSeconds` and `attempts` for `boundedRead`. |
| `Promotion.CheckoutHost` | `listing`, `modified`, `remove` and `prune` for `pruneCheckouts`. |
| `Promotion.SourceEntry` | `{ kind, bytes? }`, where only a blob carries bytes. |
| `Promotion.Contains` | `(ancestor, descendant) -> boolean`. |

### `tools/lib/release-journal.luau`

Write-once publication records beside one current record per target. Referred to as `ReleaseJournal`. See [channel promotion](release.md#channel-promotion) and [reading across checkouts](release.md#read-a-release-journal-across-retained-checkouts).

| Export | What it does |
| --- | --- |
| `ReleaseJournal.attemptPath(canonical, commit, suffix) -> string` | Returns `<stem>.<commit>.<suffix>.json`, where the stem is `canonical` without `.json`. It throws when `canonical` does not end in `.json`. |
| `ReleaseJournal.payloadPath(canonical, commit, extension) -> string` | Returns `<stem>.<commit>.<extension>` under the same rule. |
| `ReleaseJournal.statusSuffix(status) -> string` | Lowercases a status and turns underscores into hyphens. |
| `ReleaseJournal.observationPath(canonical, commit, status, bytes, digest) -> string` | Returns the attempt path whose suffix is the lowercased status and the digest of the bytes. |
| `ReleaseJournal.write(store, path, bytes) -> string?` | Writes and reads back. Returns nil, `receipt_write_failed` when the write throws, or `receipt_readback_failed` when the bytes differ. |
| `ReleaseJournal.writeOnce(store, path, bytes) -> string?` | Returns `immutable_receipt_exists` when the path already has bytes, otherwise behaves as `write`. |
| `ReleaseJournal.sameDocument(left, right) -> boolean` | True when both strings decode as JSON to deeply equal values. Nil or undecodable input is false. |
| `ReleaseJournal.writeOnceDocument(store, path, bytes) -> string?` | Like `writeOnce`, but an existing record that is the same JSON document counts as success. |
| `ReleaseJournal.record(store, canonical, commit, status, bytes, observation, digest) -> (string?, string?)` | Writes the immutable attempt record, then the current record. Returns the immutable path, or nil and the write problem. |
| `ReleaseJournal.epochSeconds(value) -> number?` | Parses a leading `YYYY-MM-DDTHH:MM:SS` as UTC epoch seconds. Returns nil for a non-string or an impossible month or day. |
| `ReleaseJournal.landedSince(attemptedAt, updateTime) -> (boolean?, number?)` | Returns whether the parsed update time is at or after the attempt, and that time. Both are nil when the time does not parse. |
| `ReleaseJournal.rooted(roots, host) -> table` | Returns `read`, `list`, `create` and `ensureDirectory` over several roots. `read` throws `conflicting journal bytes: <path>` when roots disagree. It throws at once when `roots` is empty. |

Types: `ReleaseJournal.Store` is `{ read, write }`. `ReleaseJournal.RootHost` is `{ readFile, listDirectory, createReceipt, ensureDirectory }`.

### `tools/lib/release-outcome.luau`

One live probe result per release, kept as tab-separated lines. Referred to as `ReleaseOutcome`. See [release outcomes](release.md#release-outcomes).

| Export | What it does |
| --- | --- |
| `ReleaseOutcome.classify(value, slowAfter) -> Result` | Returns `slow` when the value is over `slowAfter`, otherwise `pass`. It throws for a negative or infinite value. |
| `ReleaseOutcome.record(bytes, release, probe) -> string` | Returns the next bytes with that release's row added or replaced. An `unproven` probe never replaces an existing row. It throws for a release with spaces, a `pass` or `slow` probe without a value, or damaged bytes. |
| `ReleaseOutcome.namesFix(reason) -> boolean` | True when the reason holds the word `fix:` followed by text, in any letter case. |
| `ReleaseOutcome.refusal(bytes, limit, reason) -> string?` | Returns `release_outcome_refused:<release>` or `release_outcome_unproven:<count>`, or nil. A nil limit or a reason that names a fix returns nil before the bytes are read. |

Types: `ReleaseOutcome.Result` is one of the strings `unproven`, `pass`, `slow` and `refused`. `ReleaseOutcome.Probe` is `{ result, value? }`.

### `tools/lib/release-verdict.luau`

Reads an automated release verdict. The module returns one function, referred to as `ReleaseVerdict`. See [release verdicts](release.md#release-verdicts).

| Export | What it does |
| --- | --- |
| `ReleaseVerdict(release, verdict, required) -> string?` | Returns nil for a finished passing verdict bound to the release that includes every required check. Otherwise it returns `verdict_invalid`, `verdict_running`, `verdict_unbound`, `verdict_failed:<check>:<detail>`, `verdict_check_missing:<check>` or `verdict_failed`. |

Types: `ReleaseVerdict.Release` is `{ target, version, commit }`. `ReleaseVerdict.Check` is `{ name, ok, detail }`. `ReleaseVerdict.Verdict` is `{ state, ok, target, version, commit, checks }`.

### `tools/lib/revision-files.luau`

A caching reader of files at a Git revision. Referred to as `RevisionFiles`. See [reading a revision](release.md#read-files-from-a-git-revision).

| Export | What it does |
| --- | --- |
| `RevisionFiles.new(host) -> { read, prefetch }` | `read(revision, path)` returns resolved bytes or nil, and caches only under a full 40-character commit. `prefetch(revision, paths)` warms that cache in one batch, and does nothing for another kind of revision. |

Type: `RevisionFiles.Host` is `{ read, batch, resolve }`.

### `tools/lib/checkout-check.luau`

Runs one background check of a checkout and lets another process join its result. Referred to as `CheckoutCheck`. See [joining a background check](release.md#join-a-background-checkout-check).

| Export | What it does |
| --- | --- |
| `CheckoutCheck.encode(record) -> string` | Encodes a record as nine lines and a closing line that names the pass rule. |
| `CheckoutCheck.decode(bytes) -> Record?` | Decodes that text. Returns nil for nil bytes, for text that is incomplete or malformed, and for a record of a release before v0.57.0. |
| `CheckoutCheck.bound(bytes, candidate) -> Record?` | Returns the decoded record only when its source, tree and root equal the candidate's. |
| `CheckoutCheck.failed(record, passLine) -> boolean` | True for a `done` record whose exit code is not zero or whose last line is not `passLine`. |
| `CheckoutCheck.join(reader, path, candidate) -> Record?` | Waits while a live owner is running, then returns a `done` record bound to the candidate. A passing record also needs an unchanged checkout fingerprint. Returns nil when the candidate has no root, the file is missing, 20 reads fail to decode, or the record is not bound. |
| `CheckoutCheck.start(worker) -> Run` | Spawns a loop that waits for a ready candidate and an idle host, then runs the check once and writes its record. A run that throws is recorded with state `unavailable`. |

| Type | Meaning |
| --- | --- |
| `CheckoutCheck.Record` | `{ state, source, tree, root, owner, checkout, exitcode?, last, log }`. |
| `CheckoutCheck.Candidate` | `{ source, tree, root? }`, the checkout a check is for. |
| `CheckoutCheck.Reader` | `read`, `alive`, `wait`, `checkout` and `passLine` for `join`. |
| `CheckoutCheck.Worker` | The callbacks and settings of `start`, including optional `cache`, `name`, `load`, `alone` and `diagnostics`. |
| `CheckoutCheck.Run` | `close()` stops the loop, `settle()` waits for a running check, and `failure()` returns the log of a failed check or nil. |

### `tools/lib/ops-retention.luau`

Removes journal files of old, proven releases. Referred to as `OpsRetention`. See [journal retention](release.md#journal-retention).

| Export | What it does |
| --- | --- |
| `OpsRetention.entries(root, relative) -> { DirectoryEntry }` | Lists a journal directory, or returns an empty list when it is missing. It throws for an absolute or dotted path, or when a path part is not a directory. |
| `OpsRetention.run(root, policy, dryRun, completed?) -> { files, bytes }` | Returns the count and size of removed files, and removes them unless `dryRun` is true. It throws for a non-positive `keep`, a dry run with a completed ID, or a damaged history file. |

Types: `OpsRetention.Set` is a map from string to boolean. `OpsRetention.Target` is `{ name, current, successVersion, terminal, resolved }`. `OpsRetention.Policy` is `{ keep, history, valid, legacy, pinned, directories, identify, targets }`.

## Roblox

### `extensions/roblox/place-evidence.luau`

Pure validators that bind a place publication to one version and one destination. Referred to as `PlaceEvidence`. See [place publication evidence](roblox.md#place-publication-evidence) and [prepared inputs](roblox.md#bind-prepared-place-inputs).

| Export | What it does |
| --- | --- |
| `PlaceEvidence.exactKeys(value, allowed) -> boolean` | True when `value` is a plain table whose string keys all appear in `allowed`. A metatable, or a key that is neither a string nor userdata, fails. |
| `PlaceEvidence.version(value) -> string?` | Returns a positive whole version as a decimal string. Accepts a number or a digit string up to 9007199254740991, and returns nil for anything else. |
| `PlaceEvidence.path(universeId, placeId) -> string` | Returns the resource path `universes/<universeId>/places/<placeId>`. |
| `PlaceEvidence.url(universeId, placeId) -> string` | Returns the Open Cloud address of that place under `https://apis.roblox.com/cloud/v2/`. |
| `PlaceEvidence.matchesResponse(raw, version) -> boolean` | True when `raw` holds only `status` 200 and a `versionNumber` equal to `version`. |
| `PlaceEvidence.readback(readPlace, key, universeId, placeId, expectedRoot) -> (object?, string?)` | Calls `readPlace(key, universeId, placeId)` and keeps the scalar identity fields. Returns nil with `readback_unavailable` when the read throws or is not a plain table. Returns nil with `readback_identity_mismatch` when the path or root flag differs. |
| `PlaceEvidence.prepared(paths, bytes, hash) -> table` | Returns the artifact, project and build identity paths with their digests from `hash`, plus the artifact size in bytes. |
| `PlaceEvidence.matchesPrepared(raw, paths, isDigest) -> boolean` | True when `raw` has exactly the seven prepared fields, the three paths equal `paths`, each digest passes `isDigest` and the size is a positive whole number. |

Types: `PlaceEvidence.PreparedPaths` is `{ buildOutput, projectFile, identityFile }`. `PlaceEvidence.PreparedBytes` is `{ artifact, projectBytes, identityBytes }`.

### `extensions/roblox/place-publication.luau`

One publication attempt with a readback before and after the upload. Referred to as `PlacePublication`. See [issuing a publication](roblox.md#issue-one-journaled-place-publication).

| Export | What it does |
| --- | --- |
| `PlacePublication.run(request, host) -> (string, string, table, string?)` | Returns a status, a reason, the evidence fields to persist and the published version when one was read. It never throws for a failed upload. |

The statuses of that call are these.

| Status | Reason | When |
| --- | --- | --- |
| `REFUSED` | the readback reason, or the reason from `preflightRefusal` | The first readback failed, or the sender threw an error that the host recognizes as a refusal before any upload. |
| `AMBIGUOUS` | `publish_ambiguous`, `publish_preflight_invalid` or `publish_response_invalid` | The sender threw another error, the destination fails `validDestination`, or the response does not match the version. |
| `HOLD` | the readback reason | The upload answered correctly and the second readback failed. |
| `PUBLISHED` | `published` | Both readbacks and the response agree. |

Types: `PlacePublication.Request` is `{ key, universeId, placeId, root, artifact }`. `PlacePublication.Host` supplies `readPlace`, `publish`, `preflightRefusal`, `validDestination` and `describeFailure`.

### `extensions/roblox/place-receipt.luau`

Decoder for a stored publication receipt. Referred to as `PlaceReceipt`. See [retained receipts](roblox.md#read-retained-place-receipts).

| Export | What it does |
| --- | --- |
| `PlaceReceipt.decode(bytes, contract) -> (object?, string?)` | Returns nil and nil for nil bytes. Returns the decoded row when its contract name, target, universe, place, status and fields fit the contract. Every other input returns nil with `receipt_invalid`. |

The decoder accepts the statuses `PENDING`, `REFUSED`, `AMBIGUOUS`, `HOLD`, `PUBLISHED_AWAITING_PLAYER` and `VERIFIED`. Every status except `PENDING` needs a string `reason`. The two published statuses need all five publication fields, and `VERIFIED` also needs `playerObservation`.

Type: `PlaceReceipt.Contract` is `{ name, target, universeId, placeId, validate }`. Its `validate(row, allowed)` may add field names to `allowed` and returns whether the row is acceptable.

### `extensions/roblox/rojo-endpoint.luau`

Writes the saved Rojo endpoint for each place a project serves. Referred to as `RojoEndpoint`. See [Rojo endpoint](roblox.md#rojo-endpoint).

| Export | What it does |
| --- | --- |
| `RojoEndpoint.CONFIRMATION` | The string `Unlisted PlaceId`. `pin` stores it as the confirmation behavior unless that setting is already `Never`. |
| `RojoEndpoint.project(value) -> (Project?, string?)` | Validates a decoded project. Returns the project, or nil with `project_invalid`, `project_name_missing`, `serve_port_missing`, `serve_place_ids_missing` or `serve_place_id_invalid`. |
| `RojoEndpoint.pin(settings, project, now) -> object` | Returns a copy of the settings with the project's port, name and `now` recorded for each served place, and auto-reconnect on. It writes nothing. |
| `RojoEndpoint.pinFile(settingsPath, projectPath, io) -> (boolean, string?)` | Reads both files through `io`, pins, and writes the settings back. Returns false with `project_unreadable`, a `project` reason or `settings_invalid` without writing. A missing settings file counts as empty settings. |

## Operator

### `tools/lib/operator-brief.luau`

Derives the operator's next move from live state. Referred to as `OperatorBrief`. See [operator brief](operator.md#operator-brief).

| Export | What it does |
| --- | --- |
| `OperatorBrief.compose(sources, idle, limit) -> string` | Returns the brief text: `Next`, `Broken`, then one section per source with at most `limit` items. A source whose `read` throws becomes one broken item, so `compose` itself does not throw for it. |
| `OperatorBrief.branches(lanes, host) -> { Branch }` | Lists lane branches ahead of the trunk with their `ahead`, `behind` and `landed` counts, the lane each is stacked on, and whether that parent `moved`. |
| `OperatorBrief.lanes(lanes, host, branches) -> { Item }` | Returns one item per claimed lane and per unlanded branch: working, reported, quiet, over its cap, missing a worktree, needing a restack, or unowned. |
| `OperatorBrief.landings(lanes, host, branches) -> { Item }` | Returns waiting and running landings, a broken item when the landing process is gone, and the latest failure of each listed branch. |

| Type | Meaning |
| --- | --- |
| `OperatorBrief.Item` | `{ text, move?, broken?, kind?, lane? }`, one line of a brief. |
| `OperatorBrief.Source` | `{ name, read }`, a named section and its reader. |
| `OperatorBrief.Branch` | `{ lane, ahead, behind, landed, parent?, moved }`. |
| `OperatorBrief.Host` | `run(argv, cwd)`, `now()`, `modified(path)`, `created(path)` and `identity(pid)`. |
| `OperatorBrief.Lanes` | Paths, branch prefix, trunk, marker directory, `quietAfter`, optional `evidence(lane)`, `capSeconds(text)` and the nine `moves` templates. |

### `tools/lib/operator-process.luau`

Turns process facts into brief items. Referred to as `Process`. See [operator process](operator.md#operator-process).

| Export | What it does |
| --- | --- |
| `Process.entry(bytes, release) -> Entry?` | Returns the last recorded entry of that release, or nil. It throws `invalid entry: <line>` for a line that is not three tab-separated fields. |
| `Process.recordEntry(bytes, release, entry, size) -> string` | Returns the bytes with one appended line. It throws when the release or evidence path holds a space, or when `size` is not a positive number. |
| `Process.entered(entry, release, seat) -> { Item }` | One plain item naming who entered, or one broken item carrying the seat's move. |
| `Process.gate(files, gate) -> { Item }` | One plain item for the first file name matching the gate pattern, or one broken item with the gate's move. |
| `Process.lastRun(scoreboard) -> (string?, string?)` | Returns the label and build of the last scoreboard row, or two nils when no row matches. |
| `Process.judge(judge) -> { Item }` | Counts visible releases after the judged build. The item carries the move once the count reaches `every`, and is never broken. It throws when `every` is not a positive whole number. |
| `Process.simplify(size) -> { Item }` | Prints the size beside its target, and adds a broken item while it is over target with no simplification lane running. |
| `Process.budget(ledger, now, budget) -> { Item }` | Compares the burn rate with the allowed rate. The item is broken when over budget or when the latest reading is stale. It throws when the ledger holds no reading. |
| `Process.finishFirst(unread, unlanded, now, maxAge, review, finish) -> { Item }` | Returns a broken item per unread report and per finished lane older than `maxAge` seconds. It throws for a negative `maxAge`. |
| `Process.requireFinished(blockers)` | Throws `cannot start new work: <text>` naming the first blocker, and returns nothing when the list is empty. |
| `Process.mission(rows, runningLayers, target, move) -> { Item }` | Returns the lowest-ranked layer of the last row and the share of running lanes that name it. An empty last row returns one broken item. |
| `Process.releaseShare(releases, day, visible, target, move) -> { Item }` | Returns one item with the share of that day's releases whose reason passes `visible`. It is broken when the share is under `target`. |
| `Process.ownerWaits(checklist) -> { Item }` | Returns one item per open `- [ ]` line, or the single item `nothing waits on the owner`. |

Types: `Process.Entry`, `Process.Seat`, `Process.Gate`, `Process.Judge`, `Process.Stamp`, `Process.Budget` and `Process.Size` are the argument records of the functions above. `Process.Unlanded` is `{ lane, finishedAt }`. `Process.Layer` is `{ name, rank, finding }`. `Process.Release` is `{ day, reason? }`.

### `tools/lib/branch-age.luau`

Dates branches and detached checkouts through an injected Git runner. Referred to as `BranchAge`. See [branch age](operator.md#branch-age).

| Export | What it does |
| --- | --- |
| `BranchAge.created(run, refs, name) -> number?` | Returns when a local branch was created, in epoch seconds. It tries the oldest reflog entry, then the oldest commit ahead of the remote trunk, then the tip. |
| `BranchAge.read(run, refs) -> { Entry }` | Lists every local branch except the trunk and every other branch of the remote, each with `createdAt`. An undatable branch gets zero. |
| `BranchAge.checkouts(run, refs) -> { Checkout }` | Lists detached worktrees with the seconds their head is behind the remote trunk. Returns an empty list when the trunk time is unreadable. |
| `BranchAge.items(entries, now, limits) -> { Item }` | One item per branch: broken with kind `stale branch` at `limit`, kind `aging branch` at `warn`, otherwise plain. |
| `BranchAge.checkoutItems(checkouts, limits) -> { Item }` | One item per checkout, broken with kind `stale checkout` when it is `limit` or more behind. |
| `BranchAge.stale(entries, now, limits) -> { string }` | Returns the names of branches at or past `limit`. |

Types: `BranchAge.Run` is `(argv) -> string`. `BranchAge.Refs` is `{ trunk, remote }`. `BranchAge.Limits` is `{ limit, warn? }` in seconds. `BranchAge.Entry` is `{ name, createdAt }`. `BranchAge.Checkout` is `{ path, behind }`. `BranchAge.Item` matches the brief item without its lane.

### `tools/lib/stall-state.luau`

Formats process evidence for a stalled command. Referred to as `StallState`. See [stall evidence](operator.md#stall-evidence).

| Export | What it does |
| --- | --- |
| `StallState.LSOF` | The path `/usr/sbin/lsof`. |
| `StallState.PS` | The path `/bin/ps`. |
| `StallState.channelRows(lsof) -> { string }` | Returns the rows of an `lsof` listing whose type is `FIFO` or `PIPE`. |
| `StallState.summary(lsof) -> string` | Returns `open_fds=<n> channels=<n> [<fd>:<type>,...]` for that listing. |
| `StallState.records(pid, run) -> { Record }` | Runs both tools through `run` and returns two records, with suffixes `.lsof.txt` and `.state.txt`. A failed tool contributes an empty string. |

Type: `StallState.Record` is `{ suffix, bytes }`.

## Packages

### `tools/lib/package-skills.luau`

Generates skill pointers for installed packages. Referred to as `PackageSkills`. The packaged command is described under [package skills](packages.md#package-skills).

| Export | What it does |
| --- | --- |
| `PackageSkills.sync(host, write, lock, store, check) -> { string }` | Returns the sorted pointer directories that differ from the lock. Unless `check` is true it writes new pointers through `write` and removes retired ones through `host`. It throws for a missing package root, a hand-authored `SKILL.md` in the way, or two different skills with one name. |
| `PackageSkills.prompt(host, root) -> string?` | Returns one line naming the generated pointers under `<root>/.agents/skills`, or nil when there are none. |

`host` has the shape of the standard filesystem library. `lock` is the decoded `pkg.lock.luau`, and `store` is the package store directory.

### `tools/lib/package-notices.luau`

Renders third-party notices from the lock. Referred to as `PackageNotices`. The packaged command is described under [package notices](packages.md#package-notices).

| Export | What it does |
| --- | --- |
| `PackageNotices.render(host, lock, store) -> string` | Returns the source of a module keyed by package key, with `name`, `version`, `license`, `licenseText` and `thirdPartyNotices`. It throws when a package lacks a nonempty `LICENSE`, a manifest license ID, or a revision. |
| `PackageNotices.checkProject(lock, project, file, output, mirror?)` | Throws unless the decoded Rojo project mounts `output` as `ReplicatedStorage.ThirdPartyNotices`. It also throws for a mount of the whole package directory, or of a package that the lock does not hold. |

For `render`, `host` supplies `read(path)`, `list(directory)` and `manifest(path)`.
