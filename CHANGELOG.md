# Release history

The repository tags identify each released revision. Run `git tag --list 'v*' --sort=-version:refname` to list them.
To inspect changes between two tags, run `git log --first-parent --oneline <older-tag>..<newer-tag>`.
An entry that starts with **Breaking:** needs action from an existing adopter; [Upgrading](docs/UPGRADING.md) gives the step.

## 0.69.1

- Fixed `ResearchGate` (`tools/lib/research-gate.luau` and `tools/research-gate.luau`) to pass `--ignore=**/.lute/**` to `luau-lsp analyze` and skip the nested `cleanClone` when `CI=true`.

## 0.69.0

- Added the packaged `ResearchGate` command ([command](tools/research-gate.luau), [module](tools/lib/research-gate.luau)) and [`YardsticksHost`](tools/lib/yardsticks-host.luau), which checks a yardstick map against its shelf and acceptance ledgers.
- **Breaking:** `CheckBloat` and `BloatCheck` run the checker in Verify `v0.32.0` and need that package installed. Repin both packages [together](docs/UPGRADING.md#0690). Types, functions and findings are unchanged, `BloatCheck.check` is new, and the first run rebuilds the cache.
- Depend on Verify `v0.32.0`; new products scaffolded with `--roblox-ecosystem` start on it too.
- Removed every `.luau` size ratchet, shared the lane, landing, Git and extension test fixtures, and consolidated repeated library helpers. One delegate spec replaces copies of the specs that Verify owns.

## 0.68.0

- Added incremental per-file caching to [`BloatCheck` and `CheckBloat`](docs/api/checks.md#bloat-check) (`BloatCheck.fingerprint`, `BloatCheck.auditCached`, `<git-dir>/execute-bloat-cache.json` keyed by Git blob SHA and stat metadata, bypassed with `EXECUTE_BLOAT_FRESH=1`).
- Added declarative `exempt` process-tree patterns alongside `excludeTree` in `LanePeers.Policy` (`tools/lib/lane-peers.luau`).
- Added [`AnalysisRatchet.needsBaseline` and `AnalysisRatchet.withBaselineWorktree`](docs/api/checks.md#analysis-ratchet) to skip baseline runs on clean or zero-limit candidates and reuse one locked detached Git worktree instead of copying the repository.
- Added [`OpsSlots.withChannel` and `OpsSlots.withAll`](docs/api/landing.md#machine-wide-check-slots) for isolated named slot channels and leak-safe exclusive multi-slot acquisition, and `CheckPool.orderByWeight` to run fast checks shortest-first ahead of heavy suites.

## 0.67.1

- Added a starter [`tools/bloat.policy`](docs/api/product-kit.md#product-checks) to the product scaffold and ran `CheckBloat` on it from the generated `tools/check.luau`. An existing product can [adopt the same limits](docs/UPGRADING.md#0671).
- Depend on Verify `v0.27.1`; new products scaffolded with `--roblox-ecosystem` start on Compose 0.12.3, Facet 0.26.1, Generate 0.21.2, Play 0.46.2 and Verify 0.27.1.

## 0.67.0

- Added [`CheckBloat` and `BloatCheck`](docs/api/checks.md#bloat-check) to refuse oversized files, growing legacy files and directory trees, dumped table literals and dated entries in timeless docs, all from one policy file.
- Shared lane harness types, release field checks and runtime file selection across their consumers, and centralized the Verify setup and test fixtures. Existing interfaces and commands are unchanged.

## 0.66.0

- Added [`ReleasePipeline`](docs/api/release.md#release-pipeline) to take one commit through ordered channels with a resumable record, a dry run, a background-check hook and a guarded release checkout.
- Added [`PreparedPublish`](docs/api/roblox.md#prepared-publish) for receipt-journaled publication of one frozen place with reconciliation and preflight retries, [`CloudSelfTest`](docs/api/roblox.md#cloud-self-test) for published-place verdicts and remote check groups, and [`Workbench`](docs/api/roblox.md#workbench) for Studio windows and Rojo servers.
- Added `OperatorBrief.routing`, `release`, `alert`, `velocity`, `cadence` and `prepend`.
- Added [`WorkspaceBootstrap`, `TwinCheckout`](docs/api/lanes.md#workspace-bootstrap), [`AnalysisRatchet`, `DerivedCache` and `FeatureMatrix`](docs/api/checks.md#analysis-ratchet), and exported `Checklist.cells`.
- Accepted `<a id="...">` and `<a name="...">` anchors in the link check beside Markdown headings.

## 0.65.2

- Kept escaped pipes (`\|`) inside Markdown checklist table cells, so a cell that contains one no longer splits into extra columns.
- Passed the number of distinct lanes in the batch as an optional fifth argument to `Landing.Policy.precheck.commands(config, name, paths, base, batchSize?)`, and 1 at `enqueue`, so a policy can skip isolated tests for a single lane. Callbacks with four parameters work unchanged.
- Added `Promotion.cachedRemote(remote, ttlSeconds?, clock?)` to reuse a remote revision for 30 seconds by default without keeping missing revisions or problems.
- Added `GitBatch.remoteRef(host, remote, ref)` to read one exact remote branch with a single `ls-remote` call and no object transfer.

## 0.65.1

- Passed the trunk merge-base commit `base` as an optional second argument to `Landing.Policy.precheck.identity(argv, base)` and added optional `Landing.Policy.precheck.parallel(argv)` so read-only prechecks cache across worktrees and run concurrently between serial barriers.
- Added `GitBatch.verifyTree(host, commit, expectedTree, expected, extraPaths?)` to verify tracked blobs via one `cat-file --batch-check -Z` tree check while full-hashing only untracked fallback and `extraPaths` entries.
- Added optional local `fallback` and `write` hooks to `product-lint.definitions` and wired the product `check.luau` template to reuse verified Roblox type definitions from the primary `git-common-dir` or `$HOME/.lute/roblox/` and retry transient `curl` fetches.
- Repinned `execute`'s `verify` dependency and Roblox ecosystem template pin to `verify` `v0.25.4`.

## 0.65.0

- Added `RojoEndpoint.studioPlace(command)` to extract `placeId` and `universeId` from both macOS `-protocolString roblox-studio:...` launches and plain `--placeId` CLI flags.
- Added transient 429/5xx/error retries with 30s timeout to `OpenCloud.readPlace`, and preserved the original stage timeout reason in `Promotion.supervise` when a timed-out stage also fails capture.
- Added host hygiene helpers: `StallState.reapOrphans` to safely reap aged orphaned helper daemons (`PPID=1`), `HostLoad.footprintSystem` / `bloatSystem` / `describeBloat` to detect bloated idle processes, and optional `bloated` / `orphans` snapshot fields in `StatusFeed`.
- Repinned `execute`'s `verify` dependency to `v0.25.2` and updated Roblox ecosystem template pins to `play` `v0.45.0` and `verify` `v0.25.2` (with `compose` `v0.11.0`, `facet` `v0.26.0`, and `generate` `v0.20.0`).

## 0.64.1

- Fixed macOS dynamic swap false-holds in `HostLoad`: `parseSwap` marks `vm.swapusage` output as dynamic so `overloaded` skips fixed-swap ratio/free defaults unless overridden, added `kern.memorystatus_vm_pressure_level` probing (`memoryPressureProbe`, `memoryPressureSystem`, `pressureSystem`, `DEFAULT_MAX_MEMORY_PRESSURE = 2`), added `maxUsedSwapMiB`, and resolved `/usr/sbin/sysctl` automatically on macOS.
- Added 5s default probe caching (`DEFAULT_SAMPLE_SECONDS`) and optional `patienceSeconds` / `onHold` / `onWaive` waiver options to `CheckPool.pressureGuard`.
- Updated Roblox ecosystem template `facet` pin to `v0.26.0`.

## 0.64.0

- Gate `CheckPool` admission on host load and swap pressure via `HostLoad.parseSwap`, `HostLoad.swapProbe`, `HostLoad.overloaded` and `CheckPool.pressureGuard`.
- Detect and reap dead, capped or quiet workers in `StallState`, and escalate overdue blockers in `OperatorProcess.escalate`.
- Emit honest read-only status snapshots and generic JSON or chat-webhook event payloads with [StatusFeed](docs/api/delivery-modules.md#toolslibstatus-feedluau).
- Updated Roblox ecosystem template pins to `facet` `v0.25.3`, `generate` `v0.20.0`, and `verify` `v0.25.0` (with `compose` `v0.11.0` and `play` `v0.44.0`) and repinned `execute`'s `verify` dependency to `v0.25.0`.

## 0.63.0

- Lane hygiene now stops extending a candidate checkout path when trailing arguments exceed filesystem name limits.

- [Share check slots across processes](docs/api/modules.md#toolslibcheck-poolluau) with a separate limit for heavy work. Run fast checks first and reuse eligible passes on clean Git trees.

## 0.62.0

- [Hash working-tree files](docs/api/release.md#working-tree-blob-ids) in one Git invocation while preserving input order and duplicates.
- [Test command sequences in memory](docs/api/modules.md#extensionsluaucommand-fakeluau) with scripted results and exact argument, directory and stdin checks.

## 0.61.0

- [Verify frozen files and run independent place jobs](docs/api/release.md#frozen-files-and-independent-place-jobs) with one Git batch per file set, in-memory SHA-256 and a configurable worker limit.

## 0.60.0

- On macOS, [open a cloud place](docs/api/roblox.md#rojo-endpoint) through the Studio URL handler so Rojo loads.
- Resolve pinned Lute and Rojo binaries and Xcode Git on macOS. Each unavailable tool falls back to PATH.

## 0.59.0

Follow [Upgrading](docs/UPGRADING.md#0590) to move a product to this release.

- **Breaking:** a product scaffolded from v0.47.0 through v0.58.0 did not run in strict mode. Its `.config.luau` spelled `languageMode`, `typeErrors` and `lintErrors` in camelCase, and luau-lsp 1.70.1 and 1.71.0 read only the lowercase `languagemode`, `typeerrors` and `linterrors`, so they ignored all three without a warning. The scaffold now writes the lowercase keys, and its specification rejects a camelCase key. Rename the keys in an existing product and fix the type errors that strict mode then reports.
- `SourceText.scan`, which `UnitReuse` runs on every file that a unit reaches, takes about 28% less time and returns the same literals and texts. `check-links` probes only tracked Markdown files, and `Checklist` builds its row patterns once per call.
- Depend on Verify `v0.23.0`; new products scaffolded with `--roblox-ecosystem` start on Compose 0.11.0, Facet 0.25.0, Generate 0.19.0, Play 0.44.0, and Verify 0.23.0.

## 0.58.0

- Optimize `source-text`, `impacted-groups`, `unit-reuse`, `checklist`, `row-merge`, `land-queue`, `ops-files`, `product-lint`, `check-links`, and `check-command-results` with `--!native` and reduced allocations/string passes.
- Tighten documentation across `docs/` and `extensions/roblox/docs/` without removing agent or operator guidance.
- Depend on Verify `v0.22.3`; new products scaffolded with `--roblox-ecosystem` start on Compose 0.10.2, Facet 0.24.0, Generate 0.18.0, Play 0.43.0, and Verify 0.22.3.

## 0.57.4

Nothing changes for an existing product; its own pins stay as they are.

- A new product from the scaffold with `--roblox-ecosystem` starts on Facet 0.23.5 and Play 0.42.5.

## 0.57.3

Nothing changes for an existing product; its own pins stay as they are.

- A new product from the scaffold with `--roblox-ecosystem` starts on Facet 0.23.4 and Play 0.42.4.

## 0.57.2

Nothing changes for an existing product; its own pins stay as they are.

- A new product from the scaffold with `--roblox-ecosystem` starts on Facet 0.23.2 and Play 0.42.3.

## 0.57.1

Nothing changes for an existing product; its own pins stay as they are.

- A new product from the scaffold with `--roblox-ecosystem` starts on Compose 0.9.2, Facet 0.23.0, Generate 0.17.0, Play 0.42.2 and Verify 0.21.1.

## 0.57.0

Follow [Upgrading](docs/UPGRADING.md#0570) to move a product to this release.

- **Breaking:** upgrade for this fix first. A landing could push a change whose checks never finished. When a signal killed a check, the runtime reported exit code 0 and Execute counted a pass. Such a command now fails with 128 plus the signal number, and one that timed out fails with 124.
  - The standard landing had this fault for `setup` since v0.8.0, for group commands since v0.20.6, for prechecks since v0.44.0 and for the main `check` since v0.46.0, in each case through v0.56.0. `Lanes.land` had it from v0.3.0, and `worker-setup` steps from v0.1.0.
  - Through v0.45.0, a setup, group or precheck command that reached its time limit also counted as a pass.
  - From v0.8.0 through v0.56.0, a `beforeCheck`, `beforePush` or `install` command that reached its time limit and then exited with code 0 also counted as a pass.
  - Every reusable pass that an earlier release recorded is ignored, because a killed check could write one: `pass-records`, `unit-reuse` and `checkout-check` alike. Each cached check runs once more.
  - A `git push` that a signal killed counted as done too, and the lane's branch and worktree were then deleted. Check that each `LANDED` commit reached the remote.
  - [Find past landings it let through](docs/UPGRADING.md#find-landings-that-passed-by-mistake), and the lost pushes.
- `worker-setup` reports a Git command that failed or was killed. `check` used to call the worktree fresh when Git could not list its sources, its LFS files or its generated manifests.
- `extensions/roblox/place-transaction.luau` publishes several places as one transaction that can resume after a crash at any point. It answers `published` only when the live version of every place is the one that its own upload created, and it replaces a version from someone else only when the caller names it. `tools/lib/release-candidate.luau` freezes the checkout and files that a transaction may upload.
- `OpenCloud.liveVersion` reads which version of a place is live, with a key that has the `asset:read` scope. `listEntries` lists data store entries by prefix without ever returning part of a list, and `writeEntry` replaces one entry. `entryUrl` and `readEntry` accept a `scope`.
- Impacted groups can follow links besides requires. `project-links` adds what a Rojo project mounts, `scan-roots` adds the directories that a file declares it scans, and `pin-links` adds the packages that a file uses, so a pin change selects only the checks that reach it.
- `UnitReuse.plan` finds more of what a unit reads, so it reuses fewer stale passes. It reads each path inside every quoted string, follows a path built from literal parts such as `"docs/" .. name`, sees a named file appear or disappear and an alias move, and fingerprints the untracked and ignored files that a unit names. Paths that arrive as data and environment variables remain [the caller's duty](docs/api/checks.md#check-reuse).
- `Promotion.bounded(call, seconds, log?)` limits any call that waits and cancels it at the limit. `Promotion.supervise` can record the stage's own process ID (`pidPath`), end the stage when its parent is gone (`parentAlive`), run a callback before it kills a silent tree (`onStall`) and return the child's output (`capture`). A stage that it found silent no longer returns exit code 0.
- `LaneProcess.tree`, `processes` and `killTree` read and end a whole process tree, and `tools/lib/command-result.luau` turns a command result into one verdict.
- `land-evidence` accepts `interfaceExclude`, for paths that are not interface changes, and `waivers`, which says which waivers a project accepts, on which paths, for which lanes, and whether a text-only waiver must change quoted text alone.
- `lane-operations` accepts `landingPause`, which stops later helpers with their children while a landing runs under high load and resumes them after a crash, a failed tick or a policy change. `pruneContinuations` drops continuation requests that can never run.
- `reportedIdleSeconds` now measures the CPU time of a helper's whole process tree and ends the whole tree, so a helper that waits on a busy child is no longer ended. `reportedIdleChildren` names the children that may end with it.
- `Checklist.pins(rows, known, baseline)` requires each name a passing acceptance row cites to belong to something that runs, and lets the count of unpinned rows only fall. `Checklist.evaluators` builds the known names from registrations in code, and `ChecklistHost.pins` checks a working tree.
- The post-publish smoke check enforces `timeoutSeconds` while the probe runs. It used to compare the time only after the probe returned, so a stuck probe held the release.
- `tools/repin.luau` updates the commit recorded beside a pin with its tag, and plans every file before it writes the first. [Upgrading](docs/UPGRADING.md#repin) now moves a product from any older release in one step.
- **Breaking:** `tools/lib/lane-operations.luau` is the one lane module. `extensions/luau/lanes.luau`, `tools/tick-lanes.luau` and `tools/supervise-lanes.luau` are removed, and the package's `Lanes` export names `lane-operations`. `classify`, `Status` and `Observation` moved there, and `Landing.Config` replaces `Lanes.Landing` without the unused `otherPids` and `pausePatterns`.
- **Breaking:** `lane-operations.host` returns `tree` instead of `cpuTime`. A `cpuTime` that a host sets itself still takes precedence.
- **Breaking:** `Repin.rewrite` throws instead of leaving a recorded commit that no longer matches its tag.
- **Breaking:** Execute depends on Verify `v0.21.1`, and the product kit pins the same release, so an adopter repins Verify with Execute. Its gate also counted a killed command as passed before, and its release history lists the migration steps.
- The kit and this repository pin Lute `1.0.1-nightly.20261219`, luau-lsp 1.71.0, StyLua 2.7.0 and Rojo 7.8.1, and the workflows use the current `actions/checkout` and `actions/upload-artifact`. The oldest supported Lute stays `1.0.1-nightly.20261120`.
- The scheduled pin check reports an unreachable remote in its run summary, and no longer needs SDK types.
- `examples/ship.luau` runs each stage as a real child process under `Promotion.supervise`, and `examples/lanes.luau` runs the lane queue. The lane reference no longer names model versions.

## 0.56.0

Follow [Upgrading](docs/UPGRADING.md#0560) to move a product to this release. An entry that starts with **Breaking:** needs a step there.

- `tools/scaffold-product.luau --roblox-ecosystem` writes a Roblox project already wired into the ecosystem libraries. It pins Compose, Facet and Play as dependencies and Verify, Execute and Generate as development dependencies, mounts them in `default.project.json` with one Compose under Facet, and adds a server entry on Play's remote admission and profile session, a client entry that mounts a Facet app, a shared module, a Verify spec, a scenario with checkpoints and the four device profiles, a headless place boot, an example Generate brief, asset rules and a routed policy. The new project passes `lute run tools/check.luau` before any product code exists.
- `extensions/roblox/ecosystem/pins.luau` is the one record of those library releases. Each entry records the release tag and the commit it named. The gate's `ecosystem-scaffold` check refuses a moved tag, installs the pins into a scratch project, runs its check and requires it to reject four broken edits. `tools/check-ecosystem-pins.luau` compares the pins with the newest releases outside the gate, on a scheduled workflow, and its `--write` refuses a moved tag without `--accept-moved`.
- `tools/repin.luau` moves a pin in one command: it rewrites `pkg.luau`, aliases, lint rule paths, Rojo mounts and pinned guide links, and `--latest` takes each newest release tag while leaving commit pins alone. It checks each revision on the remote before writing, makes a shared dependency follow the package that declares it, and skips `CHANGELOG.md` and any `--exclude` path. `tools/lib/repin.luau` is its planner.
- The product check reads the Execute tools path from the `execute` alias, runs `check-links.luau`, type-checks Rojo runtime files against locked Roblox definitions when `tools/roblox-types.lock.luau` exists, and runs `tools/place-boot.luau` when present. It refuses a lock that resolves one package at two revisions. `product-lint` gains `runtimeFiles`, `definitions` and `duplicates`. Every scaffold gets `.github/workflows/ci.yml`.
- `extensions/roblox/publish-targets.luau` declares a matrix of universe, place and Rojo project, builds each target and publishes them in order through the caller's function. `extensions/roblox/publish-smoke.luau` runs a product-supplied probe after a publish and folds the result into the release-outcome record.
- `tools/lib/release-plan.luau` records what ships, its gates and its destinations before a release acts, and gives `Promotion.sequence` an `admit` reason until every required gate has passed. `tools/lib/phase-timing.luau` logs and summarizes phase durations. `examples/ship.luau` and `examples/release-single-place.luau` are worked, runnable releases; the package now ships `examples/`.
- `check-license.luau`, `check-comments.luau` and `check-leakage.luau` take the consumer's copyright line, comment patterns and deny rules as flags, and ship in the package with `tools/checks-policy.luau`.
- The public-surface check now covers every packaged module under `tools/lib` and `extensions`, and the new [module reference](docs/api/modules.md) documents each export. It states which lane module a product adopts.
- **Breaking:** Execute depends on Verify `v0.20.0`, and the product kit pins the same release, so an adopter repins Verify with Execute. Since `v0.15.0`, `Scenario.walkTraversal` became a table with a `run` function, a missing font family at Heavy weight raises `unsupported_text_metrics`, and a few simulated symbol widths at SemiBold and Bold are 1 to 2 pixels narrower. A scaffolded `pkg.luau` writes each pin across several lines, so a full commit pin stays within the formatter's width.
- The adapters for Claude and Codex document the queued harness, its command line and its limits. CONTRIBUTING.md covers setup, change rules and the release commit. The README opens with a choice of path and links the reviewer's eye and reference shelf templates.
- **Breaking:** the API reference is split into `docs/api/` pages by topic, with `docs/api.md` as the index. A link to `docs/api.md#<section>` on `main` must name the new page; links pinned to an older tag still resolve.
- **Breaking:** the adopter templates moved from the repository root to `templates/`, in the checkout and in the package.
- **Breaking:** the upgrade steps moved from the API reference to `docs/UPGRADING.md`.
- **Breaking:** `check-license.luau` no longer requires `AGENTS.md` and `README.md` beside the license file.
- The root `rokit.toml` pins Rojo, so a scaffold's tool pins are a copy of Execute's.
- The full gate needs network access for `ecosystem-scaffold`. CI passes the workflow token to the gate step as `EXECUTE_INSTALL_TOKEN`; the check hands it only to the scratch `lute pkg install` and blanks it for the scaffolded project's own check.
- A scaffolded root stays within the standard 4,096-byte cold budget with the libraries' skills counted, and the gate requires 400 bytes of headroom at a full commit pin. To make that room, the optional "Domain expertise" section moved from `templates/AGENTS.template.md` to `templates/STATE.template.md`, and a scaffold's OPERATOR.md links the seat, lane and landing commands.
- **Breaking:** `--roblox-ecosystem` writes the whole starter where it used to write only the lint config. For an existing project, scaffold into a scratch directory, or copy `extensions/roblox/ecosystem/lint.config.luau` alone.

## 0.55.2

- Allow `-- lute-lint-*` tool directives in `tools/check-comments.luau`, matching Verify's `source_directives` lint rule.
- Support user-owned universes in `OpenCloud.destinationVisibility` and `OpenCloud.publish` via mutually exclusive `userId` / `creatorType = "user"` policy fields while preserving strict group-owned enforcement.
- Add `rojoRuntimePaths` and `runtimeAliasAudit` to `tools/lib/product-lint.luau` and wire them into `templates/product/tools/check.luau` to reject Lute-only `@alias` requires in Rojo-mapped Roblox runtime code.

## 0.55.1

- Luau check reuse follows transitive imports even when an earlier string literal names the same module. Editing a nested dependency now reruns the affected check.

## 0.55.0

- `land-evidence` counts frames and clips in nested run folders, exports a narrow `Evidence.Disk` type (passing `fs` still works) and takes an optional `dataFieldsExclude` list so nested interface folders still need evidence.
- `ops-slots` `reserve(name, first, last)` takes any free slot in a range; a waiter blocks only the slots it can use, so a priority slot stays free for priority work.

## 0.54.0

- The product landing template can require evidence for visible changes through `@execute/tools/lib/land-evidence` in the existing report callback: choose paths, devices, motion indicators and review fields, and it checks distinctly labeled frames and clips against the branch diff. Capture requirements stay off by default.
- The shared report reader rejects extra verdict text and duplicate summary fields. Reports need one verdict line and each summary field once.
- `tools/scaffold-product.luau --roblox-ecosystem` selects a lint config that registers rules from the project's direct and development pins, so a pin update brings its new lint rules without registering each file. An existing project scaffolds into a scratch directory and merges `tools/land.luau` and `lint.config.luau`.

## 0.53.0

- `tools/lib/product-lint` checks a consumer's pins, aliases, dependency imports and explicit lint rule registration, and compares migration counts. It belongs to the optional ecosystem layer of the Roblox extension.

## 0.52.0

- The library roles move from the general adopter template to the Roblox extension, since Execute serves any software project. `AGENTS.template.md` no longer names any library. The new [Voidmeld ecosystem](extensions/roblox/docs/ECOSYSTEM.md) page presents those libraries as an optional add-on for Roblox products, with the table of what each owns and the boundary between a Compose design and a Generate brief. `docs/ecosystem.md` is removed.

## 0.51.0

- The adopter `AGENTS.template.md` has an "Ecosystem libraries" section: stay thin over the libraries, fix friction upstream, and a Compose design places content by semantic asset ID while Generate makes and delivers it. A new ecosystem libraries page, moved in 0.52.0, names what Compose, Facet, Play, Generate, Verify and Execute each own and sets the boundary between a design and a brief.

## 0.50.0

- The agentic standard counts skill descriptions per skills folder and charges the budget the largest folder only. No harness loads both `.agents/skills` and `.claude/skills`, so a skill and its pointer were charged twice before. `check-agentic.luau` prints the folder it charged.
- Execute depends on Verify `v0.15.0`, which implements that rule. The product kit pins the same release in `pkg.luau`, `.config.luau` and `lint.config.luau`; both pinned `v0.11.0` before.
- A scaffolded product gets `CLAUDE.md` holding the one line `@AGENTS.md`, listed as `cold`, and `.gitignore` lines that commit `.claude/skills/` where a global ignore file lists `.claude/`. The [agent harness layout](docs/api/product-kit.md#agent-harness-layout) gives the steps from `v0.49.0`.
- ACCEPTANCE.md names the evidence directory: each live run is kept under `.ops/evidence/<run>/` with `checkpoints/` and `motion/`, and the `pass:` citation uses that run name.
- The API reference states that no command clears landed briefs from `.ops/lanes/landing` and when to delete one by hand.
- Execute's own `CLAUDE.md` is the `@AGENTS.md` import, and its `.gitignore` re-includes `.claude/` before ignoring its contents.

## 0.49.0

- `check-features.luau` checks a feature map against the acceptance ledger. It fails on an acceptance row with no feature, an unknown cited ID or a broken path or link, and counts features without a scenario. Headers and ID patterns are flags.
- FEATURES.md gains an `Acceptance rows` column and optional `features/<pillar>.md` files. A scaffolded `lute run tools/check.luau` runs the check, and the product seat lists its findings.
- The acceptance ledger may be an `ACCEPTANCE.md` index that links ledger files. `Checklist.ledger` validates the whole set in link order, and the burn-down prints a line per file and the total.
- Ledger failures start with the file and line, and the burn-down prints the rerun command. The row merge driver already merges concurrent edits to different rows of one table.

## 0.48.0

- A scaffolded product runs solo mode as shipped. `lute run tools/lanes.luau` takes every lane action, and the new `tools/land.luau` lands a claimed lane only when `lute run tools/check.luau` passes on it.
- `policy.defaultMode` names the dispatch mode of a queue with no recorded setting. The product kit commits `solo` and refuses `mode delegated` until a secondary harness is declared.
- The product seat prints the dispatch mode. STATE.md records the implementation policy, and OPERATOR.md and STATE.md link the solo loop.

## 0.47.2

- Scaffold `tools/agentic.policy` for product repos and run the agentic standard check from `lute run tools/check.luau`. A new product passes after the documented install steps.
- The generated AGENTS.md routes each task through a “Where things are” table. STATE.md direction entries name the owner so a dated entry passes.

## 0.47.1

- Scaffold `lute run tools/check.luau` for product repos. It enforces strict Luau, comment and type rules, StyLua formatting, Verify lint rules, type analysis and product specs.

## 0.47.0

- Scaffold a product repo for Roblox experiences with shared operating documents, pinned tools, a lanes example and an acceptance ledger.
- Check live scenario, checkpoint frame and motion clip citations before counting a ledger pass. Checklist totals now separate `source-pass`.
- Seat the product CEO from unread reports, landings, lanes, owner decisions, an optional supervisor inbox and the ledger.

## 0.46.1

- `lanes continue` prints `QUEUED continuation for <lane>` after reading the saved request back, and fails when nothing was recorded.
- The tier guide says what 0.46.0 got wrong: tiers map to a harness's large, mid and small current models and stay in step across harnesses. They are not one model at three efforts.

## 0.46.0

- Hold new helper work for overdue reports. Read them with `lanes read`, and use `lanes wait --block` for the next result.
- Offer slots in rank order across both pools, with continuations first on ties. Space starts one minute apart by default and give busy landings and releases priority. Show the last five landing times.
- Run isolated screens at enqueue and again against the fetched trunk. Log check load and retry an isolated timeout or typechecker limit once under pressure.
- Share clean-tree check passes across helper, batch and release worktrees with `check-runner`. Batch logs count hits and misses.
- Raise the Antigravity light default from Gemini 3.5 Flash Lite to Gemini 4 Carbon. Map tiers to the current model generation and choose effort by task.

## 0.44.0

POSIX landing hosts can opt into per-lane checks with `policy.precheck`. Each lane runs its commands on the fetched trunk in a shared slot. A failing lane gets its own failure record immediately, and the passing lanes continue through the full batch checks in queue order.

## 0.43.1

Keep the fetched trunk revision stable when another fetch rewrites `FETCH_HEAD` during a landing batch.

## 0.43.0

A queued entry whose release reason names a fix runs its landing checks alone ahead of ordinary entries, so an unrelated failure cannot delay it during batch bisection.
