# Continuous quality loop

Use this loop to keep an operation improving a product around the clock, including when the owner has nothing
queued. The owner sets direction and judges taste. The operator decides, briefs, lands, releases and uses the live
product. Helpers do the hands-on work in lanes. The whole process is the six points below; the product writes its
own values for them at the top of its [state file](../STATE.template.md).

## Process

1. **One loop.** Use the live product as an established user, on the device its users hold. Fix the worst thing a
   user meets, prove the fix with a recording beside a [reference](../REFERENCE-SHELF.template.md), release it, and
   delete what the fix made unnecessary. Use prepared accounts with history, never the owner's own.
2. **One order.** The owner's reports, then broken basics, then the judge's ranking. Work one top item at a time.
   Owner feedback overrides the operator's design calls.
3. **A number before a fix.** Turn a finding into a measure a user would feel, with its bar, printed on the trunk
   by a scenario the product already has. A fix lane starts from that number and makes one change that fits its
   cap. Improve the tool that exists before building one beside it.
4. **One gate before every release.** A fast check replays a variety of established-user fixtures until each reaches
   the point where it can act. A release without it waits. A fix ships with the check that would have caught it,
   and a lane passes the landing's own check before it is queued.
5. **One scoreboard.** An independent judge runs after every N user-visible releases and grades the product against
   the rubric and the references. The operator never grades its own work.
6. **Reflect at each heartbeat.** Name what went wrong since the last one from evidence: an owner message, a failed
   check or a judge grade. Close it the same day on the [failure ladder](#failures), and land or delete one stale
   lane or held brief. When the owner changes a rule, change the state file within the hour.

The operator decides, briefs, reads reports, lands and releases. Its thread wakes on helper reports, release events
and the heartbeat, and it leaves hands-on work to helpers so its context stays small. Helpers do every hands-on
step, including using the live product and leaving it through its own quit, each on a model the operator names in
the brief. The operator tells the owner to try something only after a run shaped like the owner's own: their
device, an account as old as theirs and the place they left it. When a wait passes an hour with nothing live, it
sends the owner one line saying what blocks.

The operator's one command prints what the process depends on, each from live state with
[`operator-process`](api.md#operator-process): whether the live release was entered as an established user, a
missing gate, a due judge and whether a simplification lane is running against the size target. Every broken line
it prints can be cleared by the next release or is deleted, and a lane quiet past its cap does not count as running.

Every change, to the product or to the process, prefers deleting, folding and moving generic parts into a shared
library. Stop where further simplification would lose user-felt quality, a check that catches real breakage, or
the proof that a fix worked.

## Judge

The product configures its judge with a rubric, its proof rules and a count of user-visible releases between runs.

1. **Judge.** One judge lane, never the operator, uses the product as a user would on each device and measures it
   against the rubric, the owner's open objectives and the reference set. A missing reference is a finding. It
   adds one row to the scoreboard, named `<date> run <n> at <commit>`, and keeps the
   [feature map](../FEATURES.template.md) current.
2. **Rank.** It first checks each finding landed since its last run where users run the product, and confirms or
   reopens it. Then it ranks the five weakest things it found, worst first, each with evidence paths.
3. **Brief.** The judge writes one focused fix brief per finding, naming the problem, its evidence, what done
   looks like and the commit it was `verified:` against, and marks it `rank: <1-5>`. Ranked briefs take the next
   lane slots ahead of other held briefs.
4. **Fix and prove.** A fix lane proves its change with before and after evidence under the product's proof
   rules, for example matched recordings for user-visible work or measurements for code work. Specs alone do not
   prove a user-visible change.
5. **Land and release.** The operator reviews the proof, enqueues accepted lanes and releases each batch once.

An item the judge still finds broken after two runs goes back to the operator to rethink the approach instead of a
blind retry. If the scoreboard stalls across runs, change the loop itself: its rubric, proof rules or lane shapes.

## Lane shapes

- **QA lane.** A longer cap. The helper uses the product as a user would, fixes what it finds and
  commits each fix as soon as its checks pass. QA lanes have design latitude within owner decisions.
- **Fix lane.** One defect with a short cap.
- **Simplification lane.** One target with behavior preserved and net lines removed reported.

Each brief sizes its cap in minutes or hours within the product's bounds. A helper that hits its cap stops and
hands off its committed work.

## Failures

Log each failure that cost the owner, a release or real time, with its cost, cause and closure. Close it the same
day with the strongest of these that fits:

1. A check that refuses. A fix ships with the check that would have caught it, and a failure that repeats must become one.
2. A prompt that always runs, such as the heartbeat or a helper's instructions.
3. A deleted rule. A rule that did not prevent the failure goes; a new one stays only where a check would cost
   more than the failure, and is deleted when a check replaces it.

## Harnesses

The primary harness is the orchestrator's native workers, such as its own subagents. It is always available
and the tick never launches it, so it needs no command. An optional secondary harness is a command-line
worker the tick launches for queued lanes while it is installed and has quota. Each harness declares a heavy
model for judge, design and user-visible lanes and a light model for mechanical lanes, which ask for it with
`model: light`. When the secondary reports exhaustion, the tick holds new starts until its reset, then resumes
its unfinished lanes in place. While no secondary can take work, the tick starts nothing and lists the
waiting briefs with their primary models, so the orchestrator can start them natively.

## State

Keep the owner's direction and limits in one tracked file made from [the state template](../STATE.template.md), so
a compacted, restarted or replaced operator continues from it. What is in flight, live or broken is not written
there: the operator's command prints it from live state. The operator rereads the file when its context has been
compacted or a session starts.

Update it when direction or the process changes. Keep secrets, personal details and private links out of it. A
grant written there does not authorize anything: permission still comes from the owner or the project's authority
document.

## Capacity

The host decides how many helpers it can carry. Measure memory pressure, swap and load average under the current
lanes, set the slot count for heavy lanes, such as those that open an editor or a client, at the measured ceiling,
and limit light lanes with `lightSlots`. A slow, swapping host costs more than one fewer lane, because shared
checks time out during integration.

Slots are a ceiling, not a target. To start something more important, pause a lane, commit its work and resume
it later.

Read the usage allowance at each heartbeat and log it. An owner who must ration it sets a budget line: the share
left over the hours until it resets, checked with [`budget`](api.md#operator-process). Over it, start no helper,
stop lanes from the bottom of the order and keep the top item, the simplification lane and the judge. Without a
line, usage is logged and gates nothing.

## Landing discipline

- Review each lane when it reports and enqueue the accepted commits in the current batch.
- Watch reports by change, not by first sight, so a rewritten report is noticed.
- Make no direct pushes to the trunk while a landing runs; queue them behind it.
- After resolving a merge conflict, run the checks that each side's change relied on.
- Leave no litter. The [lane tick](api.md#laneshygiene) removes clean, idle lanes whose work reached
  trunk and reports idle unlanded work on every pass. Land or explicitly discard each `UNLANDED`
  finding within the same watch cycle. Review stray worktrees, unattached branches and remote branches.
- After every release, verify the change where users run it before reporting it. A passing [release verdict](api.md#release-verdicts)
  bound to the released version can stand in for the manual check; a missing, unbound or failing one cannot.
  Record the result as that release's [outcome](api.md#release-outcomes), so unproven releases cannot pile up.

## Operator tick

Seat the operator and run each heartbeat from the [operator template](../OPERATOR.template.md). Inspect each live
helper's recent output and file changes, and clear the stalls, unchecked briefs and cap overruns the lane tick
reports. Review the reported commits and evidence while the worktrees still exist.

Enqueue every reviewed lane with its user-facing release reason, if any. Each tick hands everything
queued to one batch landing: it rebases each lane onto the combined trunk tip, runs the checks once, splits
a failing batch in halves to isolate the failing lanes, pushes once and runs one release with the reasons
joined. The release walks its channels in order and pauses between them only where the product's `admit` holds
one. Keep servicing helper reports and dispatch while the landing runs. Entries arriving during the
landing belong to the next batch. Inspect every failure, including interrupted landings, before requeueing.
Land or explicitly discard idle work. Report verified releases and decisions requiring the owner.
