# Landing reference

## Reviewed landings on a POSIX host

Use the packaged host modules under `tools/lib` from an authorized operator entry point.
Supply repository and worktree paths, branch conventions, commands, timeouts and a queue under an
ignored operations directory. `landing.command(policy, home, argv)` dispatches `enqueue <lane> [reason]`,
`hold <lane>`, `front <lane>`, a batch `[--] <lane> [reason] [<lane> reason]...` and a guarded trunk `push`. Set `report(repo, lane)` to return the lane's
report text; `enqueue` then refuses a lane whose report lacks the [summary block](../helper-brief.md#report-summary), as
checked by `lane-reports.summaryProblem`. Set `git(argv, cwd)` to run a read-only Git command and return its standard
output. `enqueue` then refuses a lane whose worktree holds stray sed backup files, as listed by
`landing.strays(git, worktree)`. Each is a tracked or untracked path `<file>-e` beside a tracked `<file>`, which
BSD `sed -i -e` leaves behind. Set `markers(repo)` to return `{ claimed, landing }`, the directory of claim markers
and a landing directory. A queued lane's `<claimed>/<lane>.txt` then moves to `landing`, so its claim stops holding a
slot while it waits. A failed landing that pushed nothing moves it back for the fix. `lane-markers.move(from, to, lane)`
does one move and returns false when there is no marker or the destination already holds one.
Use `land-queue.inspect(dir, identity)` to read numbered queue entries in sequence order, the running batch leader's verified liveness (`alive`), and the latest failure detail per lane (`failed`). The result's `entries` carry `id`, `lane`, `sequence` and `running`. For one lane, `land-queue.laneState(dir, lane)` returns `waiting`, `running` and whether its history contains a successful landing (`landed`).

`land-queue.enqueue(dir, lane, reason)` returns the durable entry name. Enqueueing a waiting lane again replaces
its release reason in place and keeps its queue position and priority. Omit the reason to clear it.
Enqueue refuses a lane whose batch has started. Call
`land-queue.drain(dir, repo, land, log)` from the tick. A process-identity lock serializes consumers.

Each drain hands the queued entries to one batch landing, at most `maxBatch` of them when the operations policy sets it (the eighth argument of `land-queue.drain`); the rest wait for the next batch.
A waiting entry whose current release reason matches `release-outcome.namesFix` lands alone before held, fronted or ordinary work.
Updating the reason while the entry waits changes its eligibility. Multiple fixes take separate batches in queue priority order.
Ordinary waiting entries go in enqueue order. Pass an optional ninth `born(lane)` argument returning when the lane's branch was
created, or nil, to take the oldest branches first. A lane that failed and enqueued again, or waited behind slow
batches, then does not fall to the back while its branch ages. Unknown ages go last, and enqueue order breaks ties.
`land-queue.front(dir, lane)` moves a queued lane ahead of ordinary waiting entries, and `land-queue.hold(dir, lane)`
lands it alone: the next batch holds only that lane, and every other entry, including later ones, waits until it is
decided. Both return the entry name, fail for a lane that is not queued, and are cleared with the entry. `land hold <lane>`
and `land front <lane>` call them and print `HOLD <entry>` or `FRONT <entry>`. `land-queue.waiting(dir)` counts the
entries not yet in a batch, and `land-queue.withdraw(dir, lane)` removes a waiting lane's entry and returns its release
reason, refusing one that is landing now. `landing.run(policy, home, entries)` fetches
the trunk, rebases each lane in queue order onto the combined tip and fails only an entry whose rebase
conflicts beyond the configured rules. If the combined check fails, the batch logs a short failure summary before
attribution. Optional `policy.suspects(problem, lanes)` receives the full error and each candidate's
`{ name, paths }` diff and returns the matching lane names. When it finds none, `policy.groups` maps the failing
groups to the lanes whose brief or changed paths select them. Suspects are checked alone first, then the other lanes
are checked and landed as one group.
When no lane, or every lane, is attributed, the batch is split in halves until the failing lanes are isolated; the rest
still land. Each verified prefix is pushed as soon as its check passes, so a failure later in the search never delays
or undoes an earlier push. Each push whose lanes carry reasons is followed by one release with the distinct reasons joined by `; `.
Once a push succeeds its lanes have landed, even when its release then fails: each lane's `LANDED`
line names the tip it landed at and ends with a one-line `release held: <problem>` note, which the `results` ledger keeps.
The queue records the first enqueue time through reason updates and interrupted retries.
`status` shows the last five measured times to landing, newest first. It says “fix landing first” if the latest exceeds an hour.
Hosts can inject a seconds clock as the fourth argument to `enqueue` and the eleventh to `drain`.

To screen lanes first, set `policy.precheck.pool` to the shared headless slot pool and supply
`precheck.commands(config, name, paths, base)`. Each lane rebases independently onto the same fetched trunk commit, `base`.
The callback receives changed paths, including deletions, and returns ordered argument arrays to run in the lane worktree.
`land enqueue` calls it against the reviewed clean tip and its merge base with the local remote-tracking trunk.
This takes no batch lock and makes no fetch or rebase. Keep these commands cheap, such as a design round trip and
analysis of changed files. A failed screen writes the same detailed failure log as a batch and leaves the claim in place.
The authoritative batch repeats the screen after fetching and rebasing. Both stages validate report shape and
invoke the consumer's `report(repo, lane)` callback for any evidence checks.
Include any preparation those checks require. Each lane holds one priority slot through its rebase and commands.
Use serial commands that can finish inside that slot. The first failing command returns that lane for review.
Survivors keep their queue order and run the combined setup, checks and groups.

### Sharing checks across worktrees

Use [check-runner](../../tools/lib/check-runner.luau) for checks at each stage.
Create a cache with `Runner.host(absoluteDirectory, runtime, capture, fresh?)` in each process.
Use one trusted directory outside the worktrees, the same runtime identity and the same name for equivalent checks.
The capture function takes a command and process options. A custom cache can supply
`{ records, runtime, git = function(cwd) return git end }` using [pass records](../../extensions/luau/pass-records.luau).
`Runner.check(options, cache, cwd, name)` returns the result and a reuse flag.
Only a clean Git tree can hit. The runner checks the tree again before recording a pass.
Fresh runs bypass both reads and writes. Include all inputs outside the tree in the check identity.
For example, a baseline comparison needs its base revision.

```luau
local Runner = require("@execute/tools/lib/check-runner")
local Load = require("@execute/tools/lib/host-load")
local cache = Runner.host(directory, runtime, process.run)
local result, reused = Runner.check({
    label = name,
    log = print,
    load = Load.probe(process.run),
    run = function()
        return process.run(command, { cwd = tree, timeout = 900 })
    end,
}, cache, tree, name)
assert(result.exitcode == 0, Runner.detail(result))
```

Validate required completion receipts inside `run` before returning a zero exit code.
For a helper running several checks, `Runner.plan(cache, cwd, names)` gives `hits`, `pending` and
`passed(completedNames)` to record only proven successes.
Set `landing.policy.cache` to the same store. Group names are check identities.
The batch logs reused and run counts and passes only misses to the group command builder.
Set `checkName` for a reusable main check and `precheck.identity(argv)` for reusable pure prechecks.
Return nil for preparation commands. Setup, report and evidence checks always run.
For a single release check, pass `cache` and `name` to `checkout-check.start`.
For a parallel suite, use the runner per shard inside the suite. Never cache or retry a publication command.

`Runner.run(options)` runs without caching. The standard landing host logs load at start and failure.
Custom landing and release hosts supply `load` as above. The release worker accepts
`diagnostics(log)` for the complete failing output when the last line alone cannot establish the cause.
Under high failure load the runner retries one timeout or typechecker limit once.
A failed case, mixed diagnostic or unknown load prevents a retry.
Parallel hosts supply `alone(work)` to drain sibling checks before the retry.
Parallel lane prechecks reserve all slots for that attempt. For a combined command, the batch retries
identified groups separately only when other groups have recorded passes.

### Landing decisions

A landed lane's worktree and branch are removed as soon as its push and release step finish. A failed lane is reset to its
reviewed commit as soon as it fails.
`land-batch(base, entries, steps)` is the pure planning core for custom drivers. Its `steps.publish` runs once per verified prefix and raises
when that prefix did not land, failing only its lanes and returns the note when the push landed but the release held; the outcome carries it as `held`.
The outcome's `tips` and `notes` carry each landed lane's tip and note. Optional `steps.suspects(problem, lanes)` returns the lanes a failed
check is attributed to, `steps.decided(decision)` receives `{ name, tip?, note?, failure? }` the moment each lane is decided,
and `steps.progress(line)` receives each attribution or split decision.

`landing.command` writes its progress as it happens: one line per rebase, setup, check and group command with the lanes
it covers, then `passed` or `failed` with the failing shards and cases, each prefixed with a UTC time. A failed group
command is followed by one `failed shard <name>: <reason>; cases <case> | ...` line for each `Shard <name> failed:`
line in its complete output, naming in full up to four `✗` cases printed before that line. Each lane's
`LANDED` or `FAIL` line is written the moment that lane is decided, not when the batch ends. The lines go to standard
output, which the standard host sends to the batch log; set `policy.progress(line)` to send them elsewhere.
`landing.run` accepts an optional sixth `decided(decision)` argument with the same contract.

The standard host starts the batch detached and returns to helper dispatch. Each later tick records, in the
`results` ledger, every `LANDED` or `FAIL` line the running batch has already written to its log, and compares its PID
and start identity to record the rest once it ends. A lane whose rebase conflicted is restacked after the batch ends.
Entries enqueued during a landing form the next batch. A launcher may instead return the landing output as a string.
Supply an optional fifth `identity(pid)` argument to `drain` for a custom process host. Failed or
interrupted entries remain in the results ledger for review.
A failed lane's `FAIL` line names the failing shards and cases first, then `full output in <path>`: the whole check output is kept under `<queue>/failures/` and the line stays short (`land-failure`). `land-queue.held(dir)` identifies queued,
running and failed lanes for hygiene.
Supply an optional sixth `tip(lane)` argument returning the lane branch's commit, or nil, to recover
from a landing process that ended without recording a result, for example after a host restart. The
drain records each entry's tip when it first sees the entry. If the process is gone, the entry has no
release reason, and its branch still points at the recorded tip, the entry is requeued once in its
original position and logged as `REQUEUED`. A second interruption, a moved branch, or a release reason
records the interrupted failure for review. The tick passes `tip` when the host supplies
`revision(repo, ref)`; the standard host resolves it with `git rev-parse`.
A landing rebases each lane's branch, so a batch interrupted after its first rebase moves the branches it took. Supply
an optional tenth `clean(lane)` argument returning nil when the lane's worktree holds its branch with no changes, or a
problem otherwise. It replaces the tip test: such an entry is requeued once even though its branch moved, and an entry
whose worktree is dirty or mid-rebase records `interrupted landing and <problem>` for review. The tick passes `clean`,
reading the worktree under the lanes root with `git symbolic-ref HEAD` and `git status --porcelain`.

`land-host.new(policy, config)` implements the rebase and release hooks used by the landing driver.
When the release command fails, the optional `releaseHold(log)` policy function returns a one-line summary
of the release log, such as the held step and the failing checks, for the landing note.
Set `policy.detach = { state(config), resume(config) }` to release off the landing path. After the push, the batch
records each lane `LANDED` and retires it without waiting; a lane's note reads `release started: <log>`. The host
runs the release command detached with its own log, then re-enters your landing command with
`resume(config)` plus `release-done <token>`, which `landing.command` dispatches to `landing.settle`. The next batch
fetches, checks and pushes while the release runs; only a push from the primary checkout still waits for `releaseRunning`.
Releases coalesce. While one runs, a newer batch records its trunk tip and distinct reasons in `state/pending`
and its note reads `release pending: <tip>`. When the running release ends, `release-done` starts one more
release for the newest pushed tip, so at most one release is pending. A batch that finds the running release
dead settles it first. A failed or held release is written to `state/releases` as `HELD <tip> release held: ...`,
using `releaseHold(log)`, and never undoes a landing. Without `detach`, a release still runs inside the batch.
The detached release is not paused by the peer monitor. `state/releases` lists `STARTED`, `PENDING`, `RELEASED` and `HELD` lines.

Configure an optional backlog file for line union and an evidence directory. Evidence conflicts can be untracked only if Git
confirms that exact path is ignored. Execute removes the conflicting files from Git and the worktree.
Other evidence files remain available for review. Other conflicts abort the rebase and retain the lane.
The check callback can validate a complete result.

Batch landings may set `policy.groups = { rules, named, command }`. After the standard check, Execute
collects `named(repo, lane)` for every lane the candidate adds to the last verified tip: the fetched trunk, or the
tip this batch last pushed. Each rule is
`{ pattern = "^src/ui/", groups = { "layout", "input" } }`. Its Luau pattern matches repository-relative
paths changed between that verified tip and the candidate, including both sides of a rename. Lanes already pushed
were checked on their own tip, so a retry after a partial landing runs only the groups the remaining lanes select.
Execute runs `command(group)` as an argument vector in the candidate worktree once per selected group, in brief order
then rule order. A failure enters attribution, then the usual batch split. Each retry selects groups for its own tip.
A failed group is the one its `command(group)` ran. With merged `commands`, it is each selected group that
`groups.failed(detail)` names in the command's complete standard output and error, by default the `Shard <name> failed:` lines
(`land-failure`), or every selected group when none is named. The group step records these failed groups as the
command fails, and attribution maps only them to lanes. A failure outside the group commands is not attributed.
Set `groups.impacted(worktree, paths, from, tip)` to add the groups a change can affect, for example from
[impacted groups](checks.md#impacted-groups). Execute calls it with the candidate worktree, changed paths and their exact base and tip commit IDs, and adds its
names after the rule groups. Set `groups.commands(names)` to return the argument vectors for the whole selection, such as
one command that runs every selected group in parallel. Without it, Execute runs `command(group)` once per group.
Custom batch drivers receive the lanes the candidate adds as the second argument to `steps.check` and the verified
tip it builds on as the third.

Build `landing.Policy` from these five functions.

| Function | Return value |
| --- | --- |
| `config(home, lane, reason)` | A `Landing.Config`: `{ repo, worktree, branch, main, remote, setup, check, release? }`. Its `repo` is the coordinating checkout, and `setup` and `check` are argument arrays. For ordinary landings, set `release` to `{"git", "merge", "--ff-only"}` to advance the primary checkout. For a release reason, supply the publication command. Execute appends the reviewed commit. |
| `lock(repo)` | The shared landing and direct-push lock path. |
| `queue(repo)` | The queue directory, also used by the tick at `stateDir/land-queue`. |
| `commands(config)` | The result of `land-host.new` with the project's command timeouts, diagnostic summary, release-in-progress probe and release log path. |
| `peers(config)` | An inventory of the processes this coordinator owns. Add a `pool` when checks share machine-wide slots. |


`lane-peers.real(policy, worktrees)` inventories matching helpers and configured resource processes.
Supply process patterns for resources owned by the operation and helpers under the worktree root.
Set `workers` to command patterns, such as the check runner, to also pause any matching process whose working
directory is a lane worktree, whatever started it, for example a worker running inside another session. Workers are
paused with their child processes but do not mark a lane live in `helpers()`.
`withPaused` takes an owned inventory, catches newcomers during a check and resumes only acquired
processes on exit. A child release command wraps its check with `shipGuard` when `EXECUTE_CHECK_WINDOW`
is set so packaging, publishing and waiting can proceed with peers running.

## Machine-wide check slots

Point every checkout at one host directory and configure the same positive slot count.
`ops-slots.withRun(directory, priority, count, work)` passes a reservation function to the scheduler.
Reserve a worker name before starting the child, pass its ticket to `adopt` in the child, and `release`
the ticket after the worker exits. Priority remains advertised while the run waits and works.
Existing workers finish. Ordinary runs wait for priority calls to finish before taking another slot.
Waiting reservations take numbered tickets under `queue`. A free slot goes to the oldest waiting ticket whose range
contains it. A waiter whose range has no free slot does not hold up a later request that can take a different free slot.
A priority reservation yields only to earlier priority tickets. `reserve(name, slot)` waits for that one slot and takes no ticket.
`reserve(name, first, last)` takes any free slot from `first` to `last`, so a run can keep low slots free for
priority checks. Pass the configured count as `last` to set only a minimum slot, or leave `first` nil to start at slot 1.
A range reservation rescans its whole range on every retry inside the claim loop. Tickets of ended processes are skipped.
A peer pause can first drain the configured pool, pause owned workers, and release the slots to its priority check. Owner identity includes process start time for stale-slot recovery. Hosts can supply a PID identity provider.
