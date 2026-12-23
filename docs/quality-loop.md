# Continuous quality loop

The owner sets direction and taste; the operator prioritizes, reviews proof, lands, and judges; implementers follow [Helpers](#helpers). Product values live at the top of [STATE.md](../templates/STATE.template.md).

## Process

1. **One loop.** Use the live product as an established user (prepared account, never owner's), fix the worst user-felt flaw, prove with a recording beside a [reference](../templates/REFERENCE-SHELF.template.md), release, and delete obsolete code.
2. **One order.** Owner reports -> broken basics -> judge's ranking. Owner feedback overrides operator design calls.
3. **A number before a fix.** Measure the finding in an existing scenario on trunk, change one thing, remeasure; open recordings only when numbers fail.
4. **One gate before every release.** Fast replay of established-user fixtures; every fix ships with its catching check; pass landing check before queueing.
5. **One scoreboard.** Every N user-visible releases, grade against rubric/references from scenario numbers and recordings before rereading diffs.
6. **Reflect at each heartbeat.** Name what went wrong from evidence, close it same day on the [failure ladder](#failures), and land or delete one stale branch/held brief. Update state within an hour of owner rule changes.

## Workbench

Keep one trunk working tree and persistent runtimes sized to host memory. Fix shared scenario/tooling bugs in the shared library. Land through the landing queue (never push/release by hand); verify live before reporting to owner; alert owner after an hour of blocked wait.

The seat prints live [`operator-process`](api/operator.md#operator-process) facts (established-user entry, gate, due judge, size/simplification, unread reports, stale finished work, weakest scoreboard layer, daily visible release share, owner checklist). [STRATEGY.md](../templates/STRATEGY.template.md) owns outcomes; [STATE.md](../templates/STATE.template.md) owns thresholds. Prefer deleting and folding into shared libraries without losing quality or proof.

## Judge

1. **Judge**: Use product across devices, run scenarios against rubric/objectives/references, append `<date> run <n> at <commit>` to scoreboard, update [FEATURES.md](../templates/FEATURES.template.md).
2. **Rank**: Re-verify recently landed findings live, then rank top 5 weakest items with evidence paths.
3. **Brief**: Write one `rank: <1-5>` brief per finding with problem, evidence, bar, and `verified:` commit.
4. **Fix and prove**: Turn each brief into a measured change; specs alone do not prove visual/UX fixes.

Rethink items still broken after two judge runs; revise rubric/scenarios if the scoreboard stalls.

## Failures

Log failures costing owner, release, or time; close same day with the strongest fit:
1. A refusing check (mandatory for repeated failures).
2. An always-running prompt (e.g. heartbeat).
3. Delete ineffective rules (keep a rule only while cheaper than a check).

## State

Keep durable direction/limits in [STATE.md](../templates/STATE.template.md) (never live in-flight status, secrets, or personal data). Reread after compaction or restart. Authority still comes from the owner/authority doc.

## Capacity

Size open runtimes to measured memory/swap/load headroom so shared checks do not time out. Log usage at each heartbeat; enforce [`budget`](api/operator.md#operator-process) only if the owner sets a budget line.

## Helpers

Give each helper its own worktree, a [brief](helper-brief.md) with model tier and cap, and headless or dedicated runtime (never the operator's workbench). [Lane tools](api/lanes.md#lanes) schedule, cap, tick, and clean up lanes (`lightSlots` limits light lanes).

## Dispatch modes

Set via `lanes mode`:

| Mode | Who works briefs | When to use |
| --- | --- | --- |
| Solo | Operator alone | Short/judgment-heavy work; operator keeps runtimes busy. |
| [Hands](#hands-mode) | Operator + light-model hands | Long/noisy mechanical steps would flood operator context. |
| Delegated | [Helpers](#helpers) own briefs | Independent workstreams needing no shared judgment. |

## Solo mode

No helper agents; parallelize via background commands across runtimes:
1. Start from the next acceptance checklist row in order.
2. Search existing systems first; extend rather than duplicate.
3. Admit, claim, create worktree, run worker setup.
4. Build/extend the scenario first to assert behavior and capture proof.
5. Measure trunk, change, remeasure on a locked runtime, run brief checks.
6. Background long mounts/scenarios/checks/landings while advancing another lane.
7. Judge against references, land or hold, return runtime to trunk and release lock.
8. Fix forward on regressions.

Keep durable rules in operating docs, not memory.

## Hands mode

Follows [solo mode](#solo-mode) while delegating multi-minute or noisy mechanical steps to short-lived [light-tier](helper-brief.md#model-tier) hands with a task card (goal, exact commands/edits, locks, return shape, stop conditions). Hands run proofs, sweeps, triage, frame assembly, or exact edits; never design/taste verdicts, uploads, or check weakening. Operator inspects every graded frame/clip directly.

## Velocity

- `lanes wait` diffs reports/next/results against saved snapshot (or `lanes wait --block --timeout 300` for next event without moving cursor).
- `lanes continue <lane> "<note>"` archives report and resumes worktree with full cap.
- `lanes relane <lane>` recreates an aging branch cleanly onto trunk.
- `Production fix: ...` lands solo first; `land hold` / `land front` adjust queue priority.
- Measure in parallel, start scenarios near the fault, fail fast on refusals, fill helper slots, and prove launchers for real. Test candidates in clean dedicated trees, run scoped groups at landing (full suite at release gate), leave no stray processes, and batch small changes.

## Landing

- Enqueue with user-facing release reason; optional [precheck](api/landing.md#reviewed-landings-on-a-posix-host) screens lanes cheaply before batch rebase, attribution, bisect, push, and joined release.
- Never direct-push while a landing runs. Interrupted clean non-release entries requeue once.
- Remove `<file>-e` backup files before enqueueing. Clean rebase-conflict failures auto-continue once if `restack` is configured.
- Post-reboot ticks resume claimed worktrees in place; clean up idle/stray worktrees every cycle.
- Verify every release live (or via bound [release verdict](api/release.md#release-verdicts)) and record its [outcome](api/release.md#release-outcomes).

Seat the operator and run heartbeats from [OPERATOR.md](../templates/OPERATOR.template.md).
