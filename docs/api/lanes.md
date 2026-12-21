# Lane reference

## Lanes

A lane is a coding agent working on its own Git branch in a linked worktree. Anyone with read access
to the report files and processes can check their progress. To land a lane, take over its idle
worktree after review. Use the landing procedure in projects that authorize direct pushes to their
main branch. The project decides who may push, control peer processes, and release.

This section covers the host-free decision core. A product normally adopts the packaged host commands instead: the
[module reference](modules.md#lanes) says which of the two lane modules to use.

### `Lanes.classify`

`classify(lane: Observation, now: number, capSeconds: number) -> Status`

Pass one `Lanes.Observation` per lane. Supply its start time in seconds, whether its report file exists
(`reported`), and whether its process is still `alive`. Use the same clock for `startedAt` and `now`
and a positive time cap. This function only reads its arguments. It returns a `Lanes.Status` using
the first matching row.

| What you observe | Status |
| --- | --- |
| The report file exists | `reported` |
| The process has exited | `exited without a report` |
| Elapsed time has reached the cap | `over the cap` |
| The process is still within its time cap | `running` |

On hosts with `ps`, the supervision command reads the clock, checks the recorded PIDs and looks for
a report file in each worktree. Supply the cap in seconds, then five arguments for each lane.
Use a Unix timestamp for the start time and a report path unique to this run. An absolute report
path also works.

```sh
lute run tools/supervise-lanes.luau 3600 docs ../docs-lane "$started_at" report.txt "$pid"
```

The command prints the lane name, status and worktree on one line per lane. All four statuses are
normal output. Invalid arguments or a failed process inspection make the command exit with an error.

### `Lanes.selectStarts`

`selectStarts(pending: { Pending }, known: { [string]: boolean }, slots: number) -> { Pending }`

Give each `Lanes.Pending` entry a unique `name` and the path to its `brief` file. In `known`, set
a lane's name to `true` while its process is alive and to `false` after it exits. Every live lane
uses one slot, including lanes outside the queue. The function returns the first pending entries
that have never started, up to the number of free slots. It leaves both inputs alone. Duplicate
queue names, empty names or briefs, and negative or fractional slot limits raise an error.

### `Lanes.runTick`

`runTick(queue: Queue, runs: { Run }, host: QueueHost) -> ()`

To run one tick from a scheduler on a host with `ps`, give the command a slot limit, a cap in
seconds, a queue file, a state file and your project's launcher. Run it from the project root
with `execute_dir` set to the Execute checkout or installed package directory.
For example, this queue has two rows with a tab between each name and its brief path.

```sh
printf 'docs\tbriefs/docs.md\napi\tbriefs/api.md\n' > queue.tsv
lute run "$execute_dir/tools/tick-lanes.luau" 2 3600 queue.tsv runs.tsv ./start-lane
```

The command appends the name and brief path to the launcher's arguments. The launcher starts one
worker, redirects its streams, and prints its PID, a tab and its report path on one line. Give each
run its own report path, relative to the project root or absolute. A nonzero exit means the launch
failed and left no worker running.

Repeat the same command to print new reports, exits without a report and cap overruns, then fill
free slots. Each output line contains the name, status and report path. For a start, it contains
the name, `started` and the brief path. A live worker still occupies its slot after it reports or
reaches the cap. Use zero slots and omit the launcher to watch existing runs.

The command creates the state file as needed. It saves each launch before starting the next lane.
It remembers each status, so a late report prints once even after an exit. A run keeps its name in
the state file after it finishes. Use a new name for a new run. To include a worker already running,
add a tab-separated row while the scheduler is idle. The columns are name, Unix start time, PID,
absolute report path and last status (initially `running`). A dash in the PID column records an exit.
Use a separate state file for each queue and keep tabs and newlines out of names and paths.

Overlapping ticks use the same `.lock` directory beside the state file. If an interruption leaves
the lock, first confirm the tick has stopped. Its `starting` file names any launch in progress.
Check whether that worker started and add its row if missing, then remove the lock directory and
rerun the command. A launcher that returns an invalid result also leaves the lock for recovery.

In Luau, supply `pending`, `slots`, `capSeconds` and the launcher's argument array (`start`) in
`Lanes.Queue`. Pass the last saved list of `Lanes.Run` records, or an empty list on the first tick.
Each record holds `name`, `startedAt`, `pid`, `report` and `status`. An exited worker has a nil PID.
The caller runs one tick at a time against that list.

Inside a Git checkout the tick also runs [lane hygiene](#laneshygiene) under its lock before
starting workers. Set `EXECUTE_TRUNK` (default `main`) and `EXECUTE_LANES_ROOT` (default the
checkout path followed by `-worktrees`). Set `EXECUTE_EXTRA_MANAGED_ROOTS` to a colon-separated
list of directories owned by other checkout managers. The POSIX host uses Git with `merge-tree --write-tree`,
`realpath`, `lsof`, `ps` and `mktemp`. Standalone queues outside Git still supervise their workers.

| Function in `Lanes.QueueHost` | What the project supplies |
| --- | --- |
| `now()` | Return the current time in seconds. |
| `alive(pid)`, `reported(file)` | Check whether the recorded worker is alive and whether the report file exists. |
| `start(command)` | Start one lane with the supplied argument array and return its PID and unique report path. |
| `save(runs)` | Persist the whole list before returning. The tick saves observed changes and each successful start. |
| `notify(name, status, detail)` | Deliver a status line. An interruption between notification and saving can repeat it on retry. |

### `Lanes.hygiene`

`hygiene(config: Hygiene, host: HygieneHost) -> ()`

Pass the coordinating checkout (`repo`), local branch name (`trunk`) and managed directory
(`lanesRoot`) in `Lanes.Hygiene`. If a lane uses a fixed checkout for its branch, supply
`lanePath(branch)` returning its absolute path or nil for other branches. The tick resolves
symlinks on the configured path and Git's path so a temporarily detached lane still counts
as having a worktree. It checks the idle branch tip even while the checkout is detached.
List directories owned by other tools in `extraManagedRoots`, using absolute paths or paths
relative to `repo`. The tick leaves those
checkouts and their cleanup to their owner. A stale registration in one of these roots defers
Git's repository-wide worktree prune. On a live tick the pass fetches all remotes with pruning.
Set `dryRun = true` to preview cleanup using the current refs.
It checks each idle tip against the local trunk commit. A tip has landed if trunk contains it or
a conflict-free merge would reproduce trunk's exact tree, including after a squash landing.

Each `UNLANDED <lane> <commits> <age>` gives the local branch name (checkout path for a detached
HEAD), the number of commits outside trunk's history and the age of the tip in seconds. A
`DIRTY` line identifies pending worktree changes, which can give an idle lane a zero commit count.
The tick repeats findings until they clear. `REMOTE`, `NO_WORKTREE` and `STRAY` name nontrunk
remote branches, unattached local branches and linked checkouts outside the lanes root.

Only idle, clean, branch-bearing lane worktrees inside the resolved root qualify for removal.
The coordinating and primary checkouts, trunk, locks and parents of registered worktrees are
protected. The pass rechecks the checkout and worker before unforced removal, then deletes the
branch conditional on its inspected tip. A failed command prints `HYGIENE ERROR` with its reason.
Review any remaining branch on the next tick. Dry runs print `WOULD REMOVE` and skip mutations.

Supply `run(argv, cwd)`, `canonical(path)`, `busy(path, branch, refresh)`, `now()` and
`notify(line)` in `Lanes.HygieneHost`. Git output must preserve NULs, newlines and exit codes.
Resolve directory aliases, check worker ownership (including workers outside the queue), and
refresh the process census when requested. The packaged `tools/lib/lane-hygiene-host.luau`
adapter takes the config, a live lane-name predicate and an output function. It checks working
directories, open files and command lines, resolving `-C` and `--cd` paths against each process's
working directory. A temporary Git repository uses the built-in merge
rules to compare content independently of the adopter's custom merge drivers.
Custom schedulers can use the optional `QueueHost.hygiene(known)` callback or invoke the pass
directly while holding their tick lock.

### `Lanes.land`

`land(lane: Landing, host: Host) -> string`

In `Lanes.Landing`, supply the coordinating checkout (`repo`), the lane's `worktree` and `branch`,
the Git `remote` and the name of its `main` branch. Supply `setup` and `check` as argument arrays.
List the PIDs of peer lanes your coordinator owns in `otherPids`. An empty list works for a single lane.

The project supplies these functions in `Lanes.Host`.

| Function | What the project supplies |
| --- | --- |
| `run(command, cwd)` | Run the argument array in the given directory and return a `WorkerSetup.CommandResult`. |
| `releaseRunning()` | Return whether the project's release is in progress. |
| `waitForPoll()` | Wait until it is time to check again. |
| `pause(pid)` | Pause that peer and return a function that resumes the same process. Return `nil` if it has exited or was already paused. Check ownership and identity before signaling a process. Raise an error if the pause fails and leave the peer as you found it. |

To pause other work during the check, set `pausePatterns` to Luau patterns for peer command lines.
Supply `polling` in the host with these two functions from `Lanes.PeerPolling`.

| Function | What the project supplies |
| --- | --- |
| `processes()` | List the peers this coordinator owns and may pause, each with a `pid` and a `command` string. Exclude the coordinator, the check and its children. |
| `startCheck(command, cwd)` | Start the check once and return a function that waits up to the given number of seconds for its exit. Return `nil` on timeout or the command result on exit. If a host error ends the wait, finish or stop the check before raising it. |

The coordinator pauses matches before starting the check. Every three seconds while the check
runs, it asks for the list again and pauses matching newcomers. If a later scan or pause fails,
it waits for the check to finish, resumes the peers it paused and reports the error.

The coordinator waits for the current release to finish, then fetches the remote main branch and
rebases the lane onto it. On a rebase conflict it runs `git rebase --abort` and reports the error.
Setup runs in the lane. The coordinator pauses the peers for the check and calls every resume
function it acquired, even if another pause, the check, or a resume fails. A resume error identifies
the PID that needs attention.

Setup and checks must leave the same commit and a clean worktree. Once the check and resumes
succeed, the coordinator pushes that exact commit to the remote main branch with an ordinary
fast-forward push. If the push fails, the worktree and branch stay available. If main advanced,
run the landing procedure again to rebase and check the new commit.

After a successful push, the coordinator removes the worktree and deletes the lane branch only if
it still points to the checked commit. If you supply a `release` argument array, the coordinator
runs it from `repo` with the pushed commit ID appended. The release command must release that revision.
The call returns its full commit ID on success. A cleanup or release error includes the ID already
pushed so you can finish that step separately.

For an example in the source checkout, see `examples/lanes.luau`.

## Worker setup

Each `StepOutcome` records the step's `name`, its `status` (`PASS`, `SKIP`, `WARN`, or `FAIL`), and
a `detail` explaining the result. The `Host` supplies the functions `run`, `exists`, `modified`, `read`,
`write`, `remove`, and `createDirectory`.

In `Config`, specify the `base` and `inputs`. The `directories`, `lfs`, `lock`, and `manifests` fields are
optional. Each `Input` lists its generated `outputs`, its tracked `sources`, and a `regenerate` command.
The outputs are up to date only if they all exist and none is older than a tracked source.

For a lock, supply the file's `path`, a `marker` where setup can record its hash, and the `sync` command.
After a successful sync, setup records the lock file's blob hash. Setup also removes undeclared generated
manifests that match the supplied pathspec.

If the command runner throws an error or returns a nonzero exit status, `commandStep` reports `FAIL`.
If a directory exists, `directoryStep` skips it. If creating it fails, the step reports `FAIL`.
When the worktree has changes or its status can't be read, `cleanTreeStep` reports `WARN`.
Only a successful status check can confirm that the worktree is clean.

The `ensureWorktree` function reuses a worktree only if it holds the specified branch. A different branch
or a failed Git operation results in `FAIL`. `prepareCheckout` returns a result for every step, starting with
the built-in steps and ending with any you added. Check `failureCount` before continuing.

To inspect the checkout without changing files, use `freshness`. Each finding has a `kind`, `subject`,
`detail`, and `remedy`. The `DIRTY_PATH_LIMIT` constant limits how many changed paths appear in a warning.
The `firstLine` function removes trailing whitespace from the first line of text.

```luau
local outcomes = WorkerSetup.prepareCheckout(config, host, {})
assert(WorkerSetup.failureCount(outcomes) == 0)
local findings = WorkerSetup.freshness(config, host)
```

In the Execute source checkout, see `extensions/luau/worker-setup.verify.luau` for the executable specification.

This module exports the types `WorkerSetup.StepStatus`, `WorkerSetup.StepOutcome`, `WorkerSetup.Step`, `WorkerSetup.CommandResult`, `WorkerSetup.Host`, `WorkerSetup.Input`, `WorkerSetup.Lock`, `WorkerSetup.Config`, `WorkerSetup.WorktreeSpec`, and `WorkerSetup.Finding`.

Use `Config` and `Input` to generate files locally. The API has no option to copy files from a reference checkout
and the host supplies no copy operation.

### `WorkerSetup.DIRTY_PATH_LIMIT`

This constant limits how many changed paths a warning lists. The warning gives a count for the rest.

### `WorkerSetup.firstLine`

`firstLine(text: string) -> string`

`firstLine` returns the first line of text with any trailing whitespace removed.

### `WorkerSetup.commandStep`

`commandStep(name: string, command: { string }, run: ({ string }) -> CommandResult) -> StepOutcome`

The supplied `run` function executes the command. If the process fails or `run` throws an error,
the step records the failure in its result.

### `WorkerSetup.directoryStep`

`directoryStep(path: string, exists: (string) -> boolean, create: (string) -> ()) -> StepOutcome`

The step uses the supplied functions to check whether the directory exists and create it if it's missing.
It skips an existing directory and reports any error during creation.

### `WorkerSetup.dirtyPaths`

`dirtyPaths(statusOutput: string) -> { string }`

`dirtyPaths` extracts the paths from Git's porcelain status output.

### `WorkerSetup.cleanTreeStep`

`cleanTreeStep(name: string, result: CommandResult, warning: (string) -> string) -> StepOutcome`

The step reports a clean checkout if Git confirms it. If the checkout has changes, it returns a warning
with the affected paths. If it can't read the status, it warns that the worktree's status is unknown.

### `WorkerSetup.failureCount`

`failureCount(outcomes: { StepOutcome }) -> number`

`failureCount` counts steps with status `FAIL`.

### `WorkerSetup.ensureWorktree`

`ensureWorktree(spec: WorktreeSpec, host: Host) -> StepOutcome`

`ensureWorktree` creates or reuses a worktree for the specified branch. It fails if the path holds another branch.

### `WorkerSetup.prepareCheckout`

`prepareCheckout(config: Config, host: Host, after: { Step }) -> { StepOutcome }`

`prepareCheckout` creates directories, downloads file contents for LFS pointers, syncs changed dependencies,
and regenerates missing or outdated inputs. After removing undeclared generated manifests, it runs the
steps in `after` and returns the results of all steps.

### `WorkerSetup.freshness`

`freshness(config: Config, host: Host) -> { Finding }`

`freshness` inspects the checkout without modifying files. It reports when the base has moved, dependencies
are out of sync with the lock file, LFS files still contain pointers, generated inputs are missing or out of
date, or generated manifests are undeclared.

### `WorkerSetup.describeFinding`

`describeFinding(finding: Finding) -> string`

`describeFinding` turns a finding into a message that names the subject, describes the problem, and explains how to fix it.

## Dispatching capped lanes

Use `lane-operations.run(policy, action, repo, worktrees, host)` for a directory of queued briefs. Configure
the state directory, branch prefix, trunk, named resource, its slot limit and the cap bounds in seconds:
`caps = { minimum, maximum, open? }`. The first line of a brief reserves the resource with `yes` or `no`.
Set `lightSlots` to limit the lanes that do not reserve the resource; without it they are unlimited.
Finish reports before dispatching new work. `unreadSeconds` defaults to 900 and `unresolvedSeconds` to 14400.
Both clocks start at the report's modification time. `lanes read LANE` prints the current report and records its SHA-256
under `read/LANE`. Changing the report makes it unread again. A custom reader can use
`lane-reports.acknowledge(lane-reports.store(root), lane)`.
After the first limit, an unread report holds fresh dispatch. After the second, a read report also holds dispatch
until the lane enters the landing queue or continues. Archived reports and landed lanes do not count.
`status` lists blockers first and `admit` warns. Continuations and briefs with a `Production fix: <reason>`
or `blocks: ship` line can still proceed.

`landingFirst` defaults to true. The tick defers delegated launches while a batch or release runs and the
one-minute load average exceeds the logical core count. The standard host uses `uptime` and `getconf`.
Supply `load() -> { average, cores }?` on a custom host. Unknown load leaves dispatch open.
Set `releaseDir` to the repo-relative detached state directory (default `<stateDir>/release`).
A host can override the running marker check with `releaseRunning()`. The `releases` ledger also feeds
[blocking waits](../quality-loop.md#velocity).
`startInterval` is the minimum number of seconds between delegated starts, including across ticks.
It defaults to 60 with landing priority and zero otherwise. Set zero for immediate starts.

Set `helperSlots(stateDirectory)` to return a nonnegative whole number for the combined limit in delegated mode.
Return nil to use the individual pools alone. The combined limit counts each active lane once, including native claims
and lanes that reserve multiple resources. Both pools share rank order. A continuation keeps its rank and effort
and gets the first offer of a slot ahead of a fresh brief of equal or lower priority.
Lowering the limit holds new starts and claims until there is room.
A full pool reports the queued brief and its slot holders. A queued brief protects its branch during hygiene. A finished lane with a report and a missing worktree prints a recovery diagnostic on each tick. Set optional `reportedIdleSeconds` to end an identified helper after its ready report and that many seconds of unchanged cumulative CPU time. Custom hosts supply `cpuTime(pid)` and `signal` to enable this behavior.
Configure `memory = { minimumBytes, maximumSwap, units }` to require available bytes per resource unit and a maximum swap fraction. Supply host `memory()` returning `{ availableBytes, swapFraction }` or nil. Unknown readings defer resource starts. Optional `units(body)` reserves slots per brief (default one). Observed open processes already consume host memory, so only unopened reservations are charged against available bytes.
A host with individually assigned resources can set `resourceKeys(body)` to return distinct identifiers and supply `resourceInventory()` returning two maps, identifiers already open and identifiers reserved externally with their owners. Each identifier is assigned to one lane at a time, including multi-resource briefs and other starts in the same tick. Reusing open resources still requires one unit of memory headroom. A host memory sample may include a `hold` message to defer starts under operating-system pressure.
With `owners.nativeClaims = true` and a configured marker directory, `claim LANE` checks the queued brief under the scheduler lock and moves it into that directory when capacity permits. Set `maxWaitingLandings` to refuse a claim while the landing queue holds more waiting entries than that, naming the depth, so lanes are not claimed faster than landing absorbs them. The claim first creates the lane worktree on `branchPrefix .. LANE` from the trunk, through `worktreeCommand` when set, and refuses an existing path. When the policy names `setup`, the claim runs that command inside the new worktree after releasing the lock, so ticks and landings continue during a long setup. It prints `CLAIMED LANE` once setup succeeds; a failed setup keeps the claim and names the command to rerun in the worktree. Start the native worker after `CLAIMED`. A tick that finds the lock held still starts queued landings, then fails naming the lock; a rebase conflict found then is printed as `HELD` for a manual restack. Remove the marker on release. Both native and scheduled workers consume the same resource and headless pools.
A claim rewrites its marker, so the marker's modification time records when the lane was claimed. When the host supplies `bootTime()` and `modified(path)`, a tick resumes a claim made before the host last started. It does so only if the claim's worktree remains, it has no report, it is not in the landing queue, and no recorded run or helper in its worktree is live. The tick moves the marker back to the queue and records a continuation, which gets the brief's full cap and runs in place like `continue`. A claim made after the restart is left alone.
A queued brief whose worktree or report already exists never stops the tick. When the host supplies `ahead(repo, branch, trunk)` and the lane branch has commits that are not on the trunk, the brief continues in place with its full cap. Otherwise the tick prints `HELD` with the reason each tick, and `status` lists the brief as `held`.
A separate `cap: <N>m` or `cap: <N>h` line within the bounds, or `cap: none` when `open` is set, and
an assignment are required. The run ledger records each lane's cap in seconds. An optional `rank: <n>` line starts the brief
ahead of unranked briefs, lowest rank first; judges use it for their ranked findings. A required `model: heavy`, `model: medium` or `model: light` line runs the
lane on that [tier's](../helper-brief.md#model-tier) model, and `admit` refuses a brief without one. A live worker holds its slot through its report or cap overrun until it exits.
A `preview` only inventories hygiene and `status` only lists lanes. The `tick` action drains reviewed
landings, checks identity and reports, reconciles hygiene and launches eligible briefs in order.

With `owners.nativeClaims` and `prompt = { skill, never, neverAddition?, headers? }` configured, `prompt LANE` prints the native helper's
prompt from the claimed brief alone. Its first line is `model: <the tier's model on the primary harness>`, followed by `, effort: <level>` when the brief or harness names one. The rest names
the skill, brief, worktree and branch, the assigned resource or headless, each brief line whose name is in `headers`,
`never` followed by the host's optional `neverAddition`, the report path and the report summary.

Use `mode` or `lane-operations.dispatchMode(stateDirectory, default)` to read the persistent dispatch setting.
A queue with no recorded setting uses `policy.defaultMode`, a committed `solo`, `hands` or `delegated`. Without one it defaults to `delegated`.
With direct claims configured, `mode solo` keeps tick maintenance and landing active while
reserving eligible work for the operator. Claim independent briefs, start bounded background
operations, and return to each result before releasing its claim. Existing workers retain
their assignments. `mode hands` behaves like `mode solo` for the queue: the operator claims every brief and
dispatches [hands](../quality-loop.md#hands-mode) for mechanical tasks, so the tick still starts no helper. `mode delegated`
resumes automatic starts. Every switch uses the tick lock.

Declare the primary as a native harness: `{ engine, models = { heavy, medium, light }, native = true }`. It is the
orchestrator's own workers, always available, and the tick never launches it. Optionally declare a
secondary command-line harness with its executable, heavy, medium and light models, argument builder, report
destination and exhaustion detector. The tick launches lanes only on the secondary, while its executable is
available and its quota permits. A confirmed exhaustion on exit records the reset time in
`<stateDir>/<secondary>-exhausted-until`; delete it to retry sooner. New starts are held until the reset,
then the unfinished lane resumes in the same worktree on the secondary, preserving the original deadline and
reserving capacity before continuing. A completed report, unrelated failure or expired cap never triggers
a continuation.

Give `secondaries = { first, second, ... }` instead of `secondary` to keep several command-line harnesses in order.
The tick launches on the first one that is installed and not exhausted, so a lane falls through to the next harness
when the first runs out of quota. Each harness keeps its own `<stateDir>/<engine>-exhausted-until` marker and recovers
on its own. A lane that exhausted one harness resumes on the next available one in the same worktree. Give either
field, not both; `secondary` alone behaves as a one-item list. Engine names must differ from each other and from the
primary. `lane-quota` builds a terminal diagnostic detector from configured patterns and a retry
interval. It accepts relative delays, epoch resets and local clock hints.

While no secondary is configured, installed or within quota, the tick starts nothing and prints
`WAITING for native <primary> (<reason>): <lane> (<model>), ...`. With several secondaries the reason lists each one,
separated by semicolons. The line lists each brief that would otherwise
start, with the primary model it asks for and `in place` for a continuation. `status` prints the same line
without the briefs. The orchestrator starts those lanes natively and moves their briefs out of the queue,
for example into the `owners` marker directory.

For a local command, construct the standard host with `lane-operations.host`. Supply `primary`,
`secondary`, `peers`, the executable resolver and the landing entry point as an argument vector.
The host launches each secondary worker in its own worktree, passes the brief on stdin, and monitors the report.
Give each harness a stable `engine` name for the ledger. Set `command` when the secondary's executable differs from that
name, for example an absolute path. Its argument builder receives the worktree, report path, model and the tier's effort, if any. Set `reportOnStdout` for a
harness that writes its final report to stdout. Other harnesses receive their report path as an argument.
Set `promptFlag` for a command line that takes its prompt as an argument rather than on stdin: the host appends
that flag and the brief's text after the harness's own arguments.
`legacyHarness` identifies the launcher used by existing seven-column run ledgers.
Map `heavy`, `medium` and `light` to the harness's current large, mid and small models, in step with the other harnesses. Choose the tier and the reasoning effort by [work type](../helper-brief.md#model-tier).
An older generation can cost another review round on difficult decisions and erase any savings.

Either harness may set `efforts = { heavy?, medium?, light? }`, a reasoning effort per tier. The secondary
receives it as the fourth argument, and the native helper prompt prints it after the model. A harness whose models
encode their thinking level in the id, such as Antigravity's Gemini models, needs none.

`cli-harnesses.codex(options)` and `cli-harnesses.claude(options)` return ready secondaries for the Codex and Claude Code
command lines. Both take `{ models, efforts?, command?, worktree?, retrySeconds? }`. Codex runs `exec` in the worktree,
passes a tier's effort as `model_reasoning_effort`, and saves the final chat message to `<lane>.last-message` beside
the helper's `<lane>.txt` report. If Codex exits with a missing or incomplete report, the tick and lane status
identify the problem and show both paths. The host preserves the files the helper produced. Claude Code runs
headless with `-p`, uses the engine name `claude-cli` so it can sit beside a native Claude primary, and writes its
final message to stdout as the report. `worktree(tree)` maps the ledger's worktree path to the directory the tool
should open, for example a physical path behind a symlink. Both detect usage limits, rate limits and HTTP 429 as
exhaustion and retry after `retrySeconds`, one hour by default, unless the message names an earlier reset.

`cli-harnesses.antigravity(options)` runs the Antigravity command line (`agy`) headless with the brief as its `--print`
prompt, the worktree added as a workspace directory and its final message on stdout as the report. It also takes
`engine`, so one host can list it twice with different model families, each with its own quota marker, for example
`antigravity-claude` and `antigravity-gemini`. It reads rate limits, quota and `RESOURCE_EXHAUSTED` errors as exhaustion.
Antigravity names a model's reasoning level in its id (`claude-opus-5-5-high`); with `effortInModel`, give each tier a
model stem (`claude-opus-5-5`) and the harness appends the lane's effort, `medium` when none is chosen, instead of passing `--effort`.

`antigravity-harness.harness({ script, command?, models?, extra? })` returns a secondary harness that runs each
lane as a conversation in the Antigravity desktop app. It uses [`tools/antigravity-helper.luau`](../../tools/antigravity-helper.luau).
The defaults are Gemini 4 Neon at maximum thinking, Hydrogen at high thinking and Carbon. `extra(tree)` adds per-lane arguments such as
`--workspace` or `--timeout`. The helper refuses with exit 3 when the app is not running, and binds the worktree as
the conversation's workspace. It writes the final message to the report. It reports quota exhaustion in the form
the harness's detector reads. The [Antigravity adapter](../../adapters/antigravity/README.md) has the full contract.

Set `grace` in seconds to keep hygiene away from a worktree that holds a live helper started outside the
tick or that was created within that many seconds.

Set `objectives` to a backlog path to allow perpetual briefs. A brief may add `objective: <anchor>` naming
an `<a name="...">` anchor in that file. The worker is told to leave its follow-up brief in
`<stateDir>/next/<lane>.txt`. Once the lane is in the landing queue, the tick moves the follow-up into
the queue under the next numbered name, so each objective keeps one lane running.

Set `owners` with extra worktree roots, an orphan age and an optional marker directory under the state
directory, and supply `resources` to the host. Each entry gives a resource process PID, its age and
the file path it holds open. A resource held by a live lane counts against the slot limit. One older than
the orphan age whose lane worktree is gone or idle is sent `TERM`, then `KILL` after ten seconds if it
keeps the same start identity. A `<markers>/<lane>.txt` file marks a lane started outside the tick as live.

The `close` action with a PID closes one resource process now. It refuses a process with no document in a lane
worktree unless the host supplies `withExternalClose(resource, close)`. The host verifies ownership,
holds the reservation while calling `close()`, and returns its result or a refusal reason.
A live worker or marker restricts closing to callers in the owning worktree or its subdirectories.
The host resolves both directories before comparing them. Pass the shared queue repository as `repo` from every worktree.
Pass the target and optional note returned by `lane-operations.action(argv)` after the host in `run`.
See [Velocity](../quality-loop.md#velocity) for the operator's `continue` and `wait` commands.

Set `premise = { behind }` to require a `verified: <commit>` line naming the trunk commit a brief was checked
against. A queued brief without one, with a commit that is not on the trunk, or more than `behind` commits old is
`INVALID` and does not start. A marker brief is reported when its commit is missing or not on the trunk. The
`admit` action applies every brief rule to one file and fails with the reason, before a lane starts outside the tick.
Supply `stacked(repo, branch, trunk, prefix)` to make `admit` print a `WARN` when the lane's branch holds another lane's
commits that are not on the trunk. It returns those lanes' names. The standard host supplies it.
Set `checkBrief(body, repo)` to add the product's own brief rules, such as naming only check groups that exist. A returned
reason makes the brief `INVALID` and fails `admit`, so a bad brief is refused before it starts instead of at landing.

Set `restack = { note }` to restack a lane automatically. When a landing fails on a rebase conflict, the lane's
worktree is clean and it has not failed that way before, the tick runs `continue` for it with `note`. Write the note
to tell the worker to rebase its commits onto the trunk, resolve each conflict keeping both sides' intent, rerun its
brief's checks and write its report. The reviewer enqueues after reviewing the report. Otherwise the tick prints
`HELD <lane>` with the reason, and the operator restacks it. The tick passes the matching `restack(lane, reason)`
function as the seventh argument of `land-queue.drain`. The second argument carries the optional release
reason, which the tick asks the worker to include in its report.
When the host supplies `branchCreated(repo, branch)`, the tick passes it for each lane's branch as `born`, so landings
take the oldest lane branches first. `branch-age.created(run, refs, branch)` dates a branch the way `branch-age.read` does.

Set `relane = { landing, hold }`, two directories under the state directory, with native claims to enable
`relane LANE`. It refuses a lane with a live worker, uncommitted changes or a landing in progress. It records the lane
branch's commits ahead of the trunk and withdraws its waiting landing. It writes `queue/<next>.txt` from the claim or
landing marker's header block, with `verified:` moved to the trunk when the host supplies `revision`. The new brief
asks the worker to cherry-pick those commits in order, rerun checks and report the results with any release reason.
The reviewer enqueues after review. The command then deletes the worktree and branch unmerged and moves the
marker to `hold` with a `Relaned as <next>` note naming the commits. `lane-operations.relaneName(lane)` names the next
lane: `12-name` becomes `12r-name` and `12r-name` becomes `12rr-name`.

Set either limit of `stall = { waiting?, resource? }` in seconds. Each tick prints `STALLED` for a brief that has waited that long since
it was last written, and for a resource process that old with no open document. Supply `resources` for the second.
