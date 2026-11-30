# Continuous quality loop

Use this loop to keep workers improving a product around the clock, including when the owner has nothing
queued. The owner sets direction and judges taste. The CEO keeps the queue full, lands results and verifies
them where users run the product. Workers run lanes.

## Governing rules

- **Pareto.** A few problems cause most of the user-felt quality gap and most of the code complexity.
  Judges rank, and the top of the latest ranking always takes the next slots.
- **As simple as possible, but no simpler.** Every change, to the product or to the process, prefers
  deleting, folding and moving generic parts into a shared library. Stop where further simplification
  would lose user-felt quality, a check that catches real breakage, or the proof that a fix worked.

## Order of work

1. **Owner items.** Take the highest open owner item first. Owner feedback overrides CEO design calls.
2. **Weakest area.** Otherwise take the weakest area from the latest refill findings. Rank by what users
   meet first.
3. **Simplify continuously.** Reserve a fixed share of the lanes, usually one, for removing code: deletions,
   folds, generated files built instead of committed, and generic parts moved into shared libraries.

## Judge, fix, re-judge

The loop runs as a cycle the product configures with three inputs: its judges, its rubric and its proof rules.

1. **Judge.** A judge lane measures the product against the rubric, the owner's open objectives, and a
   [reference set](../REFERENCE-SHELF.template.md) with measured values. A missing reference is a finding. Judges are
   product-supplied: one may use the product as a user, such as a browser playthrough of a web app or
   example programs against a library's API, and keep the feature map current;
   another may measure the codebase and keep a codebase report current.
2. **Rank.** Each judge ranks the five weakest things it found, worst first, each with evidence paths.
3. **Brief.** The judge writes one focused fix brief per finding, naming the problem, its evidence, what done
   looks like and the commit it was `verified:` against, and marks it `rank: <1-5>`. Ranked briefs from the latest judge take the next lane slots
   ahead of other held briefs.
4. **Fix and prove.** A fix lane proves its change with before and after evidence under the product's proof
   rules, for example matched frames and clips for user-visible work or measurements for code work. Specs
   alone do not prove a user-visible change.
5. **Land and release.** The CEO reviews the proof, enqueues accepted lanes and releases each batch once.
6. **Re-judge.** The next judge run checks each landed finding where users run the product and confirms or
   reopens it before ranking again.

A judge runs as a perpetual objective lane on a product-set cadence and writes its own next-run brief, so
judging never stops. An item a judge still finds broken after two runs goes back to the CEO to rethink the
approach instead of a blind retry.

The loop's health signal is the share of judged features rated good rising and the code scorecard falling.
If either stalls across judge runs, change the loop itself: its judges, rubric, proof rules or lane shapes.

## Lane shapes

- **QA lane.** A longer cap. The worker uses the product as a user would, fixes what it finds and
  commits each fix as soon as its checks pass. QA lanes have design latitude within owner decisions.
- **Fix lane.** One defect with a short cap.
- **Simplification lane.** One target with behavior preserved and net lines removed reported.

Each brief sizes its cap in minutes or hours within the product's bounds. A worker that hits its cap stops and
hands off its committed work.

## Failures

Log each failure that cost the owner, a release or real time, with its cost, cause and closure. Close it the same
day with the strongest of these that fits:

1. A check that refuses. A fix ships with the check that would have caught it, and a failure that repeats must become one.
2. A prompt that always runs, such as the heartbeat or a worker's instructions.
3. A rule, deleted when a check replaces it. Leave the rule where a check would cost more than the failure.

## Harnesses

The primary harness is the orchestrator's native workers, such as its own subagents. It is always available
and the tick never launches it, so it needs no command. An optional secondary harness is a command-line
worker the tick launches for queued lanes while it is installed and has quota. Each harness declares a heavy
model for judge, design and user-visible lanes and a light model for mechanical lanes, which ask for it with
`model: light`. When the secondary reports exhaustion, the tick holds new starts until its reset, then resumes
its unfinished lanes in place. While no secondary can take work, the tick starts nothing and lists the
waiting briefs with their primary models, so the orchestrator can start them natively.

## State

Keep the operation's working state in one tracked file made from [the state template](../STATE.template.md), so
a compacted, restarted or replaced operator continues from it. It holds the owner's standing direction, what is
in flight and live, what waits on the owner and what they declined. The operator rereads it when its context has
been compacted or a session starts, and checks it against the trunk, the queue and the last release before
acting on it.

Update it when direction changes, a phase starts or ends, or work is handed off. Ticks, lane progress and check
results stay in their own records. Keep secrets, personal details and private links out of it. A grant written
there does not authorize anything: permission still comes from the owner or the project's authority document.

## Refill

When no judge is configured or the queue runs low, refill it from three independent inputs. Workers run all
three. The CEO does not review in its own context, so its attention stays on landing and judgment.
1. **Output review.** A read-only worker reviews recent captures or outputs against the project's quality bar
   and ranks the ten weakest user-visible areas with evidence paths.
2. **Codebase review.** A read-only worker measures size by area, growth, committed generated files,
   duplication, dead code and extraction candidates, and ranks the highest-yield simplifications.
3. **Feature playthrough.** A worker uses every feature on the [feature map](../FEATURES.template.md) end to
   end, records whether it was reachable and worked and the worst thing an expert user would notice, fixes
   only blockers and ranks features worst first.

The CEO turns the merged rankings into queued lane briefs, each naming the problem, its evidence and what
done looks like.

## Capacity

Measure the host before raising concurrency: memory pressure, swap and load average under the current lanes.
Set the slot count for heavy lanes, such as those that open an editor or a client, at the measured ceiling
and record the reason. Limit light lanes as well with `lightSlots`. A slow, swapping host costs more than one
fewer lane, because shared checks time out during integration.

Prefer a few lanes on the top of the ranking to many lanes across it. A full set of slots is not a reason to
raise the limit: to start something more important, pause a lane, commit its work and resume it later.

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

## CEO tick

Seat the operator and run each tick from the [operator template](../OPERATOR.template.md). Inspect each live
worker's recent output and file changes, and clear the stalls, unchecked briefs and cap overruns the lane tick
reports. Review the reported commits and evidence while the worktrees still exist.

Enqueue every reviewed lane with its user-facing release reason, if any. Each tick hands everything
queued to one batch landing: it rebases each lane onto the combined trunk tip, runs the checks once, splits
a failing batch in halves to isolate the failing lanes, pushes once and runs one release with the reasons
joined. The release walks its channels in order and pauses between them only where the product's `admit` holds
one. Keep servicing worker reports and dispatch while the landing runs. Entries arriving during the
landing belong to the next batch. Inspect every failure, including interrupted landings, before requeueing.
Land or explicitly discard idle work. Report verified releases and decisions requiring the owner.
