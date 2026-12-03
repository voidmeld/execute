# Changelog

Execute follows [semantic versioning](https://semver.org). While the version is `0.x`, a minor release
may change a public contract.

## 0.20.4

- The Velocity section adds proof trees that hold the candidate exactly, landings checked against what they touch
  with the whole suite at the release gate, and helpers that leave nothing running.

## 0.20.3

- A lane policy can set `checkBrief(body, repo)` to refuse a brief with the product's own rules at admit and tick
  time.

## 0.20.2

- The lane tick relaunches a lane that dies within two minutes of starting with no report, once, then leaves it
  for review.
- The quality loop gains a Velocity section, and the Codex adapter documents the queued-lane command, real worktree
  paths and the sandbox choice.

## 0.20.1

- The lane tick clears a secondary harness's exhaustion stamp once a run of that harness, started after the
  last exhausted run, reports. A stamp parsed from an old limit message no longer holds every lane on the primary
  after the quota is back.

## 0.20.0

- Helpers are optional again: the guide's [Helpers](docs/quality-loop.md#helpers) section, the
  [helper brief](docs/helper-brief.md) and the agent adapters return. The operator keeps the workbench, decides,
  lands and judges; a helper takes an independent part in its own worktree and never drives the operator's
  runtimes, so two drivers never compete for one window.

## 0.19.0

- One operator does all the work, with no subagents: the guide, operating steps, skill and templates no longer
  hand work to helpers. Every handoff cost a cold start and lost context, and scenarios now give the operator the
  verification that helpers used to supply.
- **Removed** the helper brief, the expertise lane brief and the agent adapters from the package. The lane,
  dispatch and capacity modules stay, unchanged, because the batch landing uses them.

## 0.18.0

- The operator judges the product itself after every N user-visible releases, from scenario numbers and recordings
  beside the references, and writes its grades before rereading what it changed. A separate judge agent is
  optional. Numbers that anyone can rerun keep the grade honest without paying a second agent to learn the product.

## 0.17.0

- The quality loop is written for one operator who does the work itself on a
  [workbench](docs/quality-loop.md#workbench): one working tree that follows the trunk and runtimes that stay open
  and connected to it, with scenarios as the proof. An operation that handed each fix to a helper paid for a cold
  start and a lost handoff every time.
- Helpers are optional and described in one section. The lane, harness and capacity modules are unchanged for
  adopters who use them.
- Scenario and tooling faults go into the shared testing library in general form, not around it in the product.
- **Changed guidance.** The guide drops the separate lane-shape, harness and operator-tick sections. The judge
  remains the one separate agent.

Existing modules and their defaults are unchanged.

## 0.16.0

- The [six points](docs/quality-loop.md#process) gain "a number before a fix": a finding becomes a measure a user
  would feel, printed by a scenario the product already has, and a fix lane starts from it. Operations that fixed
  from a description alone spent several lanes on one finding.
- The budget line is optional. An owner who rations usage keeps it under [capacity](docs/quality-loop.md#capacity);
  otherwise usage is read and logged and gates nothing.
- The process names who does what in one paragraph: the operator's thread wakes on reports, release events and the
  heartbeat, helpers do every hands-on step on a named model, and the owner is told to try something only after a
  run shaped like their own.
- [`simplify`](docs/api.md#operator-process) prints the product's size beside its target and lists an idle
  simplification lane as broken while the size is over it.
- Each heartbeat lands or deletes one stale lane or held brief, and every broken line the operator's command prints
  can be cleared by the next release or is deleted.

Existing modules and their defaults are unchanged.

## 0.15.0

- The quality loop is [six points](docs/quality-loop.md#process): one loop, one order, one gate before every release,
  one scoreboard, one budget line and a reflection at each heartbeat. An operation can hold all of it in mind, so it
  no longer depends on a long procedure being followed.
- [Operator process](docs/api.md#operator-process) gives the operator's command the four things that process depends
  on, from live state: whether the live release was entered as an established user with evidence, a missing gate,
  a judge due after a set number of user-visible releases, and a burn rate over the budget line.
- The state template holds the owner's direction, the process and the limits. What is in flight, live or waiting
  comes from the operator's command instead of a note that goes stale.
- **Changed guidance.** The quality loop no longer has a three-reviewer refill, several judges, a judge on a clock
  cadence or a fixed share of lanes for simplification. One independent judge runs on a count of user-visible
  releases, the operator never grades its own work, and the budget line decides how many helpers run.

Existing modules and their defaults are unchanged.

## 0.14.0

- The [operator brief](docs/api.md#operator-brief) prints what is broken and the next move from live lane, branch and
  landing state, so an unattended operation does not depend on a handoff note or a long procedure being followed.
- The operator template's heartbeat runs that command instead of restating its checks.

Existing behavior and defaults are unchanged.

## 0.13.0

- [Release outcomes](docs/api.md#release-outcomes) record one measured live result per release. With a limit set,
  releases are refused after that many unproven ones or a refused one, unless the reason names a fix.
- `lane-operations` accepts an optional `premise` rule: a brief names the trunk commit it was verified against,
  and the tick and the new `admit` action report a missing, unknown or stale one.
- The new `close` action closes one resource process only when its open document is in a finished lane's
  worktree, so an operator cannot close a working lane's tool by PID.
- An optional `stall` rule makes the tick report briefs that wait too long and resource processes with no open document.
- An [operator template](OPERATOR.template.md) holds the seat checklist and the heartbeat, and the quality loop
  closes each failure with a check before a prompt before a rule.

`lane-operations.action` also returns the target of `admit` and `close`. Defaults are unchanged.

## 0.12.0

- A [state template](STATE.template.md) and the quality loop's [state section](docs/quality-loop.md#state) keep an
  operation's working state in one tracked file that survives context compaction, a new session or a handoff.

## 0.11.0

- `Promotion.sequence` accepts an optional `admit(channel)` that names why a channel may not start yet, such as a
  missing smoke test of the previous channel. The sequence holds that channel before staging it.
- `lane-operations` accepts an optional `lightSlots` limit for lanes that do not reserve the named resource, in
  rank order like the resource's own slots. Without it those lanes stay unlimited.
- The quality loop reserves a fixed share of lanes for simplification instead of every other lane, and prefers a
  few lanes on the top of the ranking.

## 0.10.1

- Publish `tools/lib/promotion.luau` in the package. 0.10.0 documented the channel promotion module but left it out of the published files, so installed consumers could not require it.

## Unreleased

- A POSIX host module for [channel promotion](docs/api.md#channel-promotion) moves one reviewed commit
  through ordered release channels. It confirms before every stage that the checkout and the remote still
  name the source, proves each publication from its journal before the next channel, and supervises a
  stage in a child process that is killed when its current phase stops sending heartbeats. A release
  journal module records each target's publication outcomes immutably and resolves an ambiguous upload
  from a readback of the destination.
- The Roblox extension gains an [Open Cloud module](docs/api.md#open-cloud). It publishes a place version
  only after introspecting the key and reading the destination universe, retries rate limits and server
  failures, and reports an ambiguous upload with enough evidence to reconcile it. It also checks that an
  asset key can create assets for one group only before an upload or a permission grant.
- **Breaking.** The primary lane harness is now native: the orchestrator's own workers, declared with
  `native = true` and no command or arguments. The tick launches lanes only on the secondary command-line
  harness. While no secondary is configured, installed or within quota, the tick starts nothing and prints
  `WAITING for native <primary>` with each waiting brief and its model, so the orchestrator starts them
  itself instead of the tick spawning a second copy of it. Secondary exhaustion holds new starts until its
  reset and then resumes unfinished lanes in place. The primary outage hold, its
  `<primary>-exhausted-until` file, `ENGINE OUTAGE` lines and quick-exit requeue are removed. To migrate,
  replace the primary's `command`, `args`, `reportOnStdout` and `exhaustedUntil` with `native = true`.
- Optional POSIX host modules under `tools/lib` run a whole operation from configuration: capped lane
  dispatch with an exclusive resource and slot limit, primary and secondary worker harnesses with heavy
  and light models, outage holds, perpetual objective lanes, ranked judge briefs, cleanup of resources left
  by finished lanes, batch landing with one check and one release, machine-wide check slots, release
  journal retention and release verdicts. See [the API](docs/api.md#reviewed-landings-on-a-posix-host).
- The [quality loop](docs/quality-loop.md) adds its governing rules, the judge, fix and re-judge cycle,
  harness fallback and the batch-landing CEO tick.

## 0.2.2

- Clearer documentation.

## 0.2.1

- The operating guide and project templates explain how to pick a request from a software project's backlog,
  check the change before pushing, and release it. Each backlog item describes what a user should be able to
  see or do. The guide gives examples for a web app, a command-line tool, and a library.
- The optional [platform extension](extensions/roblox/README.md) now uses the platform's own terms for what
  developers build and the people who use it. The wording applies to the guides for the editor, live clients, and assets.

## 0.2.0

**Migrating from 0.1.x.** Move current permissions, hard rules, and the commands for checking and releasing
changes into your project's `AGENTS.md`. Move open requests into the [backlog](BACKLOG.template.md) in the
owner's words. Before you retire the old operating documents, save any information you still need about an
unresolved release, rollback, or rights question. Follow the [operating guide](docs/OPERATING.md) for new
work and helper assignments.

Before you update the commit your project uses, remove calls to `landing`, `retention`, `guarded-surface`,
and `commit-policy`. Push the commit that passed the checks through the route your project allows.
Keep any required policies for access, commits, and retention in your project. For instructions on taking
captures, see the [platform operations guide](extensions/roblox/docs/ROBLOX.md#captures).

## 0.1.4

- The operating skill uses the project's permissions to determine who may assign work, return a change, or
  integrate it. The playbook explains how to resume an interrupted integration, preserve original evidence,
  complete the record of what was integrated, and track transactions with external services. The handover
  procedure records who takes responsibility when a role changes hands.
- The [platform extension](extensions/roblox/README.md) now explains how to recover when sign-in is required
  and which user profile to use.

## 0.1.3

- Both operating skills and the adapters read the project's root `AGENTS.md` to find its permissions, current
  work, and commands. If a helper doesn't have permission to integrate a change, it checks the change and returns it.
- The gate checks relative links against the list of files in the package. The documentation identifies
  examples and specifications that are available only in the source checkout.

## 0.1.2

- The package includes `tools/check-links.luau`, which checks links and anchors in Markdown files that Git tracks.
  From your project root, run `lute run .lpm/execute@<commit>/tools/check-links.luau` to check your own files
  with the installed copy. The checker requires `git`. You can find the command under `metadata.commands` in `pkg.luau`.

## 0.1.1

- Execute now uses version 0.1.1 of its development dependency, Verify.

## 0.1.0

- This is the first versioned release of Execute. The `pkg.luau` file declares the `lute pkg` package and its
  development dependency. Install it with `lute pkg install --vendor`.
- Execute requires Lute `1.0.1-nightly.20261120` or newer.
