# Continuous quality loop

Use this loop to keep one operator improving a product around the clock, including when the owner has nothing
queued. The owner sets direction and judges taste. The product chooses who implements changes under [Helpers](#helpers).
The operator sets priorities, reviews the proof, lands changes and judges the released product. The whole process is the six
points below; the product writes its own values for them at the top of its [state file](../templates/STATE.template.md).

## Process

1. **One loop.** Use the live product as an established user, on the device its users hold. Fix the worst thing a
   user meets, prove the fix with a recording beside a [reference](../templates/REFERENCE-SHELF.template.md), release it, and
   delete what the fix made unnecessary. Use prepared accounts with history, never the owner's own.
2. **One order.** The owner's reports, then broken basics, then the judge's ranking. Work one top item at a time.
   Owner feedback overrides the operator's design calls.
3. **A number before a fix.** Turn a finding into a measure a user would feel, with its bar, printed on the trunk
   by a scenario the product already has. Make one change and run the same scenario again. Running a scenario costs
   nothing and reading its numbers costs little, so open a recording only when a number fails. Improve the
   scenario that exists before building a tool beside it.
4. **One gate before every release.** A fast check replays a variety of established-user fixtures until each reaches
   the point where it can act. A release without it waits. A fix ships with the check that would have caught it,
   and a change passes the landing's own check before it is queued.
5. **One scoreboard.** After every N user-visible releases the operator judges the product against the rubric and
   the references, from scenario numbers and recordings, and writes its grades before rereading what it changed.
   Numbers and references keep the grade honest; a separate judge agent is optional.
6. **Reflect at each heartbeat.** Name what went wrong since the last one from evidence: an owner message, a failed
   check or a judge grade. Close it the same day on the [failure ladder](#failures), and land or delete one stale
   branch or held brief. When the owner changes a rule, change the state file within the hour.

## Workbench

The operator keeps one working tree that follows the trunk and one set of runtimes that stay open for the whole
session: one per part of the product a scenario runs in. The implementer proves the candidate revision in its
assigned runtime and returns the results for review. The heartbeat checks each runtime is open and
connected, and the host's measured memory sets how many there are.

Scenarios are the proof and the place rough edges show. When a scenario or its tooling fails the operator, the
fix goes into the shared testing library in general form, not around it in the product.

The landing takes a commit from the working tree, checks it on the combined trunk tip and releases it; the
operator does not push or release by hand. Verify the change where users run it before reporting it. The operator
tells the owner to try something only after a run shaped like the owner's own: their device, an account as old as
theirs and the place they left it. When a wait passes an hour with nothing live, it sends the owner one line
saying what blocks.

The operator's one command prints what the process depends on, each from live state with
[`operator-process`](api/operator.md#operator-process). It shows whether the live release was entered as an established user,
a missing gate, a due judge, and whether the product is over its size target with no simplification under way. Every
broken line names work the operator can resolve.

Before admitting another lane, read all outstanding reports and resolve finished work older than the
age set in state. Print the blockers first and use the same check in dispatch. Read the latest scoreboard
row and show its weakest layer, finding and current share of running lanes against the strategy target.
At review, count the day's confirmed releases using their recorded enqueue reasons to measure the
user-visible share. Keep one repository checklist of decisions waiting on the owner. Continue delegated
work while those decisions are open. The [strategy](../templates/STRATEGY.template.md) owns the outcomes and the
[state file](../templates/STATE.template.md) owns operating thresholds and escalation policy.

Every change, to the product or to the process, prefers deleting, folding and moving generic parts into a shared
library. Stop where further simplification would lose user-felt quality, a check that catches real breakage, or
the proof that a fix worked.

## Judge

The product configures its judge with a rubric, its proof rules and a count of user-visible releases between runs.

1. **Judge.** The operator, or a separate agent if the owner wants one, uses the product as a user would on each
   device, runs the scenarios, and measures it against the rubric, the owner's open objectives and the reference set. A missing reference is a finding. It
   adds one row to the scoreboard, named `<date> run <n> at <commit>`, and keeps the
   [feature map](../templates/FEATURES.template.md) current.
2. **Rank.** It first checks each finding landed since its last run where users run the product, and confirms or
   reopens it. Then it ranks the five weakest things it found, worst first, each with evidence paths.
3. **Brief.** It writes one brief per finding, naming the problem, its evidence, what done looks like and the
   commit it was `verified:` against, and marks it `rank: <1-5>`.
4. **Fix and prove.** The implementer turns each brief into a number, then a change, under the product's proof rules.
   Specs alone do not prove a user-visible change.

An item the judge still finds broken after two runs is rethought instead of retried. If the scoreboard stalls
across runs, change the loop itself: its rubric, proof rules or scenarios.

## Failures

Log each failure that cost the owner, a release or real time, with its cost, cause and closure. Close it the same
day with the strongest of these that fits:

1. A check that refuses. A fix ships with the check that would have caught it, and a failure that repeats must become one.
2. A prompt that always runs, such as the heartbeat.
3. A deleted rule. A rule that did not prevent the failure goes; a new one stays only where a check would cost
   more than the failure, and is deleted when a check replaces it.

## State

Keep the owner's direction and limits in one tracked file made from [the state template](../templates/STATE.template.md), so
a compacted, restarted or replaced operator continues from it. What is in flight, live or broken is not written
there: the operator's command prints it from live state. The operator rereads the file when its context has been
compacted or a session starts.

Update it when direction or the process changes. Keep secrets, personal details and private links out of it. A
grant written there does not authorize anything: permission still comes from the owner or the project's authority
document.

## Capacity

The host decides how many runtimes stay open. Measure memory pressure, swap and load average with them open and a
check running, and keep the count at the measured ceiling. A slow, swapping host costs more than one fewer
runtime, because shared checks time out during integration.

Read the usage allowance at each heartbeat and log it. An owner who must ration it sets a budget line: the share
left over the hours until it resets, checked with [`budget`](api/operator.md#operator-process). Without a line, usage is
logged and gates nothing.

## Helpers

Record the implementation policy in the product's state file. An operator can implement changes directly, delegate
independent jobs, or queue every change for helpers. With full delegation the operator writes briefs, reviews reports
and evidence, lands and judges. Helpers make every product, tooling and documentation edit, including recording the
operator's grades in tracked files. Give each helper its own worktree, a [brief](helper-brief.md) with the model named and a cap,
and review its commits like any other change. A helper never drives the operator's workbench runtimes; it works
headless or in a runtime of its own, so two drivers never compete for one window. The [lane tools](api/lanes.md#lanes)
start, cap, tick and clean up helper lanes; a command-line harness such as Codex takes queued lanes while it is
installed and has quota, and `lightSlots` limits light lanes. A helper that hits its cap stops and hands off its
committed work.

## Dispatch modes

The owner sets one of three modes with `lanes mode`:

| Mode | Who works the briefs | Use it when |
| --- | --- | --- |
| Solo | The operator, alone. | The work is short or judgement-heavy and the operator can keep every runtime busy. |
| [Hands](#hands-mode) | The operator, with light-model hands for long or noisy mechanical steps. | Runtimes or checks run for minutes and their output would flood the operator's context. |
| Delegated | [Helpers](#helpers) own whole briefs. | Independent workstreams that need no shared judgement. |

## Solo mode

In solo mode the operator executes every brief itself and starts no helper agents. Its parallelism comes from
background work: several lanes stay in flight at once, each on its own runtime, and the operator never waits on a
command.

1. **Start from a checklist row.** Take the next row of the product's acceptance checklist in the one order. The
   row names the bar, its source and the scenario that measures it.
2. **Look before adding.** Search for an existing system that already does the job and tune or extend it. Read the
   live value, not configuration nothing reads. A second system beside the first is a defect.
3. **Brief, claim and set up.** Admit the brief, claim it, create its worktree from the trunk and run worker setup
   before the first edit.
4. **Scenario first.** Build the row's scenario if it does not exist: it asserts the behaviour, measures the row's
   number and captures the frames or clip that prove it.
5. **Measure the trunk, change, measure again.** Lock a free runtime, prove the trunk and then the candidate at
   every required view, and run the checks the brief names.
6. **Background every long step.** Runtime mounts, scenario runs, check groups, playthroughs, landings and releases
   run in the background, chained in one command when they depend on each other. While they run, start the next
   lane on another runtime, review a finished one, or merge a library pull request whose gate passed.
7. **Judge, land and release the runtime.** Land when the number meets the bar or moves clearly toward it and the
   recording is clearly better than the reference comparison; otherwise record the finding and hold the brief. Keep
   the evidence with the lane, return the runtime to the trunk and release its lock.
8. **Fix forward.** When a landed change duplicates or breaks something, the next lane repairs it.

Keep durable operating rules in the product's operating document, not in its state file or an agent's memory.
Memory points at the documents and holds no rules of its own.

## Hands mode

In hands mode the operator owns every brief, claim and verdict and follows the [solo loop](#solo-mode). It gives
long or noisy mechanical steps to hands: short-lived agents on the [light tier](helper-brief.md#model-tier) that carry
out one task card and return a short structured result. Hands keep that output out of the operator's context and keep every runtime busy
while the operator judges.

- **When to hand off.** Hand off a step that waits on a runtime or check group for minutes, or whose output runs past
  a screen. Do a one- or two-call check inline: writing a card costs more than running it.

- **Hand tasks.** Prove a candidate on a locked runtime and return the failed checks, metrics and frame paths. Sweep
  or bisect a value against named checks. Gate a branch and enqueue it. Triage which checks fail and whether the trunk
  fails them too. Assemble frames or clip strips. Apply an edit the operator wrote out exactly and run the named
  checks.
- **Never hand tasks.** Choosing what to build, art or taste verdicts, deciding a candidate is clearly better,
  uploads, editing a check so it passes, and anything the product's rules reserve for the operator.
- **Task card.** Each hand gets the goal, the exact commands or edit, the runtime and lock it may hold, the result
  shape to return and the stop conditions. A failed step is reported, not worked around.
- **Locks.** A hand takes and releases runtime locks only through the product's runtime tools, returns the runtime to
  the trunk when the card says so, and never stops a runtime mid-mount. One writer per worktree.
- **Review.** The operator looks at every frame or clip it grades, never only a hand's description of it, and checks
  any surprising result before acting on it.

## Velocity

Run `lanes wait` between reviews. Its first call shows existing reports, follow-up requests and landing results. Later calls compare file contents with the last delivered snapshot in the lane root, print changed paths with short excerpts, and exit. With no changes the call waits. Use one foreground waiter per lane root.

To wait for the next event from now, run `lanes wait --block`. Add `--timeout 300` to return silently after five minutes.
This leaves the ordinary wait cursor untouched. It prints new reports, including continuation results, exits without reports,
and new landing or release results. Queuing a continuation or starting a release does not wake it.

Without the tools, keep a copy of `reports/*.txt`, `next/*.txt` and `land-queue/results`, plus the lane names marked `continue` in column nine of `runs.tsv` under their relative names. Start with an empty copy. Scan into a second directory, diff against the saved copy, and show changed paths and a few lines. On change, keep the scanned directory as the next baseline and return. Otherwise sleep briefly and repeat.

The loop is as fast as its slowest wait, so remove waits before adding work.

Use `lanes continue <lane> "<note>"` when a reported lane needs another pass. It preserves
the report as `reports/<lane>.<n>.txt` and appends the operator's note to the brief. The next
eligible tick resumes the existing worktree with its commits and local edits, giving the worker
the original cap from relaunch. The worker must have exited, its tree must exist, and the lane
must be outside the landing queue and still unlanded. The command prints `QUEUED continuation for <lane>`
after reading back the saved request. A refusal fails the command and leaves the report available for review.

Use `lanes relane <lane>` when a finished lane's branch nears the branch age limit before it lands. It deletes the
worktree and branch unmerged and withdraws its waiting landing. It parks the marker in the hold directory with a note
naming the commits. The fresh brief asks the worker to carry the work onto the trunk, rerun checks and write a report
with any release reason. The reviewer enqueues the new lane after reviewing the report.
Give a repair a release reason such as `Production fix: restore sign-in`. The next batch takes one named fix alone
and runs its checks before other waiting work. For other entries, `land hold <lane>` requests a solo landing and
`land front <lane>` moves the entry ahead of ordinary work.

- **Measure in parallel.** Keep one runtime per area open and target each by id. Run a scenario in every runtime
  that has one to run, in the background, never inside a call that can time out and leave a runtime playing.
- **Start where the fault is.** A fault late in a long route gets a scenario start point that seeds the earlier
  progress, so each rerun takes minutes, not the whole route.
- **End refusals at once.** A run that can never start reports a refusal and stops; it does not poll to its deadline.
- **Fill every helper slot.** Queue independent work so each slot stays busy. A lane that dies at startup is
  relaunched once by the tick, then left for review. With the owner's consent a helper runs without a sandbox, so
  it can commit and run every check; its brief still forbids pushing, landing and releasing.
- **Prove a launcher by launching it.** A change to how a tool or helper starts is run once for real before it lands;
  comparing argument lists proves nothing about the tool.
- **Prove in a tree that holds the candidate exactly.** Give each runtime its own permanent tree that its sync
  server serves; a proof checks the candidate commit out there under a lock and returns the tree to the trunk after.
  Never merge candidates into the operator's tree to test them: a conflict leaves the run on partial code.
- **Check a landing against what it touches.** A landing runs each group named in its briefs or mapped from its changed paths once. The release gate
  runs the whole suite once. Running the whole suite at both stops everything behind the slowest check.
- **A helper leaves nothing running.** No scheduled jobs, launch agents or loops outlive its report; a leftover holds
  a slot and starves the queue.
- **Batch small changes** into one landing.

## Landing

- Enqueue each change with its user-facing release reason, if any. Re-enqueue a waiting lane to correct its reason.
  With a [precheck policy](api/landing.md#reviewed-landings-on-a-posix-host), each lane first runs its cheap checks alone
  on the fetched trunk in a shared headless slot. A failure returns that lane for review immediately.
  One batch landing rebases onto the combined trunk tip, runs the checks once, pushes once and runs one release
  with the reasons joined. A failing check is summarized before attribution. Suspect lanes are checked alone
  and the rest land together.
  Only an unattributed failure is split in halves. The batch log shows each step and each lane's result as it is
  decided. The release walks its channels in order and pauses only where the product's `admit` holds one.
- Make no direct pushes to the trunk while a landing runs; queue them behind it. When a landing process ends
  without a result, for example after a host restart, the tick requeues each of its entries once if the lane's
  worktree is clean and on its branch and the entry has no release reason. Inspect every other failure, including
  a dirty or mid-rebase worktree and a second interruption, before requeueing.
- Remove stray backup files before enqueueing. A product that sets the landing policy's `git` has `enqueue` refuse a
  lane whose worktree holds `<file>-e` beside a tracked `<file>`, which BSD `sed -i -e` leaves behind.
- A product that sets `restack` has the tick continue a lane whose landing failed on a rebase conflict, once, if its
  worktree is clean. The note tells the worker to rebase onto the trunk, keep both sides' intent, rerun its checks and
  write a report with any release reason for the reviewer to use when enqueueing. Admit warns, and the operator brief
  lists, a lane based on another lane's branch.
- After a host restart, the tick resumes in place each claimed lane that has a worktree, no report and no live
  worker. A queued brief whose worktree already exists continues when its branch has commits and is otherwise held.
- Leave no litter: land or explicitly discard idle work, stray worktrees and unattached branches in the same
  watch cycle.
- After every release, verify the change where users run it. A passing
  [release verdict](api/release.md#release-verdicts) bound to the released version can stand in for the manual check; a
  missing, unbound or failing one cannot. Record the result as that release's
  [outcome](api/release.md#release-outcomes), so unproven releases cannot pile up.

Seat the operator and run each heartbeat from the [operator template](../templates/OPERATOR.template.md).
