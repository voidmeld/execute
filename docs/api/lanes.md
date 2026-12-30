# Lane reference

## Lanes

A lane is an agent working on its own Git branch in a linked worktree. `tools/lib/lane-operations.luau` (see [module reference](lane-modules.md#lanes)) dispatches briefs, monitors reports/caps, drains [reviewed landings](landing.md#reviewed-landings-on-a-posix-host), and runs [lane hygiene](#lane-hygiene). `run` takes all host operations via `Deps` (see `examples/lanes.luau`).

### `LaneOperations.classify`

`classify(lane: Observation, now: number, capSeconds: number) -> Status` returns the first matching status (positive `capSeconds` required):

| Observation | Status |
| --- | --- |
| Report file exists (`reported`) | `reported` |
| Process exited (`not alive`) | `exited without a report` |
| `now - startedAt >= capSeconds` | `over the cap` |
| Otherwise | `running` |

## Lane hygiene

`LaneHygiene.run(config: Config, host: Host)` (`extensions/luau/lane-hygiene.luau`) runs each tick. `Config`: `{ repo, trunk, lanesRoot, extraManagedRoots?, lanePath?, dryRun? }`. `Host`: `{ run, canonical, busy, now, notify }`.

- Live ticks fetch remotes with `--prune`; `dryRun` prints `WOULD REMOVE` without mutating.
- Compares each idle tip against local `trunk` (ancestor or conflict-free merge reproducing `trunk` tree, handling squashes). Protects primary/coordinating checkouts, `trunk`, locks, `extraManagedRoots`, and parents of registered worktrees.
- Rechecks busy/clean state before unforced worktree removal and conditional branch deletion. Emits `REMOTE`, `STRAY`, `UNLANDED <lane> <commits> <age>`, `DIRTY`, `HELD`, `NO_WORKTREE`, `WOULD REMOVE`, `REMOVED`, or `HYGIENE ERROR`.
- `tools/lib/lane-hygiene-host.luau` is the POSIX host (real Git, `lsof`, `ps`, resolving `-C`/`--cd`, using a temporary Git repo for driver-independent merge checks).

## Worker setup

Prepares and checks isolated worktrees without copying from reference checkouts. Types: `WorkerSetup.StepStatus` (`PASS`, `SKIP`, `WARN`, `FAIL`), `WorkerSetup.StepOutcome`, `WorkerSetup.Step`, `WorkerSetup.CommandResult`, `WorkerSetup.Host`, `WorkerSetup.Input`, `WorkerSetup.Lock`, `WorkerSetup.Config`, `WorkerSetup.WorktreeSpec`, `WorkerSetup.Finding`.

| Export | Behavior |
| --- | --- |
| `WorkerSetup.DIRTY_PATH_LIMIT` | Max changed paths listed in a dirty-tree warning. |
| `WorkerSetup.firstLine(text) -> string` | First line with trailing whitespace stripped. |
| `WorkerSetup.commandStep(name, command, run) -> StepOutcome` | Runs command; nonzero, signal, timeout, or throw yields `FAIL`. |
| `WorkerSetup.directoryStep(path, exists, create) -> StepOutcome` | Skips existing dir, creates missing, `FAIL` on error. |
| `WorkerSetup.dirtyPaths(statusOutput) -> { string }` | Extracts paths from Git porcelain status. |
| `WorkerSetup.cleanTreeStep(name, result, warning) -> StepOutcome` | `PASS` if clean, `WARN` if dirty or status unreadable. |
| `WorkerSetup.failureCount(outcomes) -> number` | Count of `FAIL` outcomes. |
| `WorkerSetup.ensureWorktree(spec, host) -> StepOutcome` | Creates or reuses worktree for branch; `FAIL` if path holds another branch. |
| `WorkerSetup.prepareCheckout(config, host, after) -> { StepOutcome }` | Creates dirs, pulls LFS pointers, syncs changed lock, regenerates stale inputs, removes undeclared manifests, runs `after`. |
| `WorkerSetup.freshness(config, host) -> { Finding }` | Read-only check for moved base, out-of-sync lock, LFS pointers, stale inputs, undeclared manifests. |
| `WorkerSetup.describeFinding(finding) -> string` | Formats subject, problem, and remedy. |

## Dispatching capped lanes

`lane-operations.run(policy, action, repo, worktrees, host, target?, note?)` manages queued briefs under `<stateDir>/queue`.

- **Brief format**: Line 1 reserves the named resource (`yes`/`no`). Requires `cap: <N>m|<N>h|none` (within `caps = { minimum, maximum, open? }`), `model: heavy|medium|light` (see [model tier](../helper-brief.md#model-tier)), optional `effort:`, optional `rank: <n>` (lowest first), and assignment.
- **Pools & limits**: Resource slots, optional `lightSlots`, optional `helperSlots(stateDir)` combined cap, `memory = { minimumBytes, maximumSwap, units }`, optional `units(body)`, `resourceKeys(body)` + `resourceInventory()`. `landingFirst` (default true) defers delegated starts during active landings/releases when 1m load > cores; `startInterval` defaults to 60s (0 if not `landingFirst`).
- **Report gating**: `unreadSeconds` (default 900) and `unresolvedSeconds` (default 14400) hold fresh dispatch until reports are read (`lanes read LANE` -> SHA-256 under `read/LANE`, or `lane-reports.acknowledge`) and enqueued/continued. Continuations and `Production fix:` / `blocks: ship` bypass.
- **Dispatch modes**: `mode` / `dispatchMode(root, default?)` reads `<root>/dispatch-mode`, `policy.defaultMode`, or `delegated`. `solo` and `hands` (see [hands mode](../quality-loop.md#hands-mode)) keep tick maintenance/landing active without launching helpers; `delegated` launches helpers automatically.
- **Native claims**: With `owners.nativeClaims = true`, `claim LANE` checks capacity (and `maxWaitingLandings`), creates the worktree (via `worktreeCommand`), runs `setup` outside the lock, and prints `CLAIMED LANE`. `prompt LANE` builds the native helper prompt from `prompt = { skill, never, neverAddition?, headers? }`. Ticks resume pre-reboot claims in place if no report/worker/landing exists. Existing worktrees with commits ahead continue in place; otherwise print `HELD`.
- **Harnesses**: Primary is native (`{ engine, models, efforts?, native = true }`). `secondary` or ordered `secondaries` launch CLI helpers (`cli-harnesses.codex`, `cli-harnesses.claude`, `cli-harnesses.antigravity`, or `antigravity-harness.harness` via [`tools/antigravity-helper.luau`](../../tools/antigravity-helper.luau) and [Antigravity adapter](../../adapters/antigravity/README.md)). Exhaustion writes `<stateDir>/<engine>-exhausted-until` (via `lane-quota`) and falls through to the next harness or prints `WAITING for native <primary>`. `lane-operations.host` builds the POSIX host (`command`, `reportOnStdout`, `promptFlag`, `legacyHarness`, `grace`).
- **Actions**: `preview` inventories hygiene; `status` lists lanes/blockers; `tick` drains landings, checks identity/reports, runs hygiene, and launches eligible briefs; `admit` validates a brief; `wait`, `read`, `claim`, `prompt`, `close`, `continue`, `relane`, `mode`.

### Pausing helpers during a landing

`landingPause = { keep, spare? }` stops launched helpers beyond the first `keep` while a landing runs and load > cores (printing `PAUSED`/`RESUMED`). `keep` also caps delegated starts/claims during landings. `spare` patterns exempt children holding [check slots](landing.md#machine-wide-check-slots). Process identities are persisted under `<stateDir>/landing-pauses` for crash recovery.

### Ending a reported helper

`reportedIdleSeconds` ends a helper that wrote its report and used no CPU across its process tree for that duration (`TERM`, then `KILL` after 10s, printing `ENDING <lane>`). `reportedIdleChildren` restricts which child patterns may be ended.

### Pruning stale continuations

`pruneContinuations` drops `continue` requests without a worktree or live helper (printing `PRUNED <lane>`): `landed` drops landed/relaned lanes; `missing` also drops lanes whose brief left the queue.

### Other lane rules

- `objectives`: Backlog path for perpetual briefs (`objective: <anchor>`); writes follow-up to `<stateDir>/next/<lane>.txt`, promoted to queue on landing enqueue.
- `owners` + `resources`: Counts external resource holders against slots, kills orphaned resources past `orphanAge`, and supports `close <pid>` (with optional `withExternalClose`). See [Velocity](../quality-loop.md#velocity) for `continue`/`wait`.
- `premise = { behind }`: Requires `verified: <commit>` on trunk within `behind` commits. `stacked` warns on `admit`; `checkBrief(body, repo)` adds custom rules.
- `restack = { note }`: Auto-continues clean lanes once after a rebase-conflict landing failure. `branchCreated` feeds `born` to `land-queue.drain` (oldest branches first).
- `relane = { landing, hold }`: `relane LANE` withdraws waiting landing, writes `queue/<next>.txt` (`lane-operations.relaneName`), deletes worktree/branch, and moves marker to `hold`.
- `stall = { waiting?, resource? }`: Prints `STALLED` for briefs or idle resources past limits.

## Workspace bootstrap

`tools/lib/workspace-bootstrap` turns [worker setup](#worker-setup) into one project command.
`WorkspaceBootstrap.parse(arguments, base)` reads `[<worktree-path> [--branch=<name>]] [--base=<ref>] [--check]`.
`WorkspaceBootstrap.run(options, workspace, host)` returns the exit code:

- With a path, it creates or reuses the worktree and runs your `command(options)` inside it.
- Without a path, it prepares the current checkout, then runs the `after` steps.
- With `--check`, it lists what is stale and changes nothing.

## Twin checkout

`tools/lib/twin-checkout` keeps immutable snapshots of commits beside a long-lived checkout, so an open editor never sees a half-switched tree.

- `TwinCheckout.stage(host, spec)` prepares `<builds>/<commit>` with your `setup` and returns its path. It reuses a finished snapshot and hard-links unchanged files from `active`, so never edit a snapshot in place.
- `TwinCheckout.sync(sync)` stamps a generation and waits until the editor reports that generation and commit. It restarts an unreachable server once.
- `TwinCheckout.prune(host, keep)` removes old snapshots. It keeps the active one, the `recent` newest, any with a `marker` file and any commit named in `lock` or `inUse()`.

Hold your own lock around these calls. Make `inUse` return the running commands and open files, and throw when it cannot list them.
