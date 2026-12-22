# Upgrading

Follow the section for each release between your pin and the new one, oldest first. A release with no section needs only the [repin](#repin).
The [release history](../CHANGELOG.md) lists what each release changed and marks breaking changes.

## Repin

Run the repin command from the product root. It names each pin once and rewrites every place that pin appears.

```sh
lute run .lpm/execute@<current rev>/tools/repin.luau execute=<new rev> verify=<new rev>
lute pkg install --vendor
lute run .lpm/execute@<new rev>/tools/package-skills.luau
lute run tools/check.luau
```

The command ships from 0.56.0 on. On an older release, run it once from a checkout of the new one instead, before you change any pin by hand:

```sh
git clone --depth 1 --branch <new rev> https://github.com/voidmeld/execute ../execute-next
lute run ../execute-next/tools/repin.luau execute=<new rev> verify=<new rev>
```

Then continue with the install above. This moves straight to the new release, so no release between needs its own repin.

It rewrites the `rev` in `pkg.luau` and in any file that records the pin, with the `commit` recorded beside it. It also rewrites each `<name>@<old rev>` mount in aliases, lint rule paths and Rojo projects, and pinned `/blob/<old rev>/` links to that library.
It reads every tracked text file except the lock and `CHANGELOG.md`, and `--exclude=<path>` skips another file. It prints each file it changed.
Before it writes, it fetches each named revision and refuses one the remote does not hold, a name that is not pinned, and a revision that is not a release tag or full commit.
When a pin's remote cannot be read, the command warns and nothing follows that pin on that run.
A dependency that another pinned package declares follows that package: with Facet pinned, Compose moves to the revision that Facet release declares, and a different explicit Compose is refused.
Pass `--latest` to move every tag pin to its newest release tag. A pin on a full commit moves only when you name it.
Review the release history of each library before you commit.
Commit `pkg.luau`, `pkg.lock.luau`, the skill pointers and the rewritten files together.

## 0.57.0

Run the [repin](#repin) with `execute=v0.57.0 verify=v0.21.0`, then apply what the release changed.

- A check, setup or build command that a signal or a timeout ended now fails. Upgrade for this fix first, then [look for landings it let through](#find-landings-that-passed-by-mistake). A custom runner should return the whole result, with `signal`, `timedOut` and `ok`, so the callers can tell. Use [`CommandResult.passed`](api/modules.md#toolslibcommand-resultluau) for your own checks of a command result.
- `extensions/luau/lanes.luau`, `tools/tick-lanes.luau` and `tools/supervise-lanes.luau` are gone. The `Lanes` export of the package now names `tools/lib/lane-operations.luau`, so [replace what you used](#replace-the-old-lane-modules).
- Remove `otherPids` and `pausePatterns` from a landing configuration. The standard landing never read them; `Landing.Policy.peers` names the processes a landing pauses.
- `lane-operations.host` measures the CPU time of a helper's whole process tree and no longer returns `cpuTime`. A host that sets its own `cpuTime` keeps it.
- The kit pins Lute `1.0.1-nightly.20261219`, luau-lsp 1.71.0, StyLua 2.7.0 and Rojo 7.8.1. Copy `rokit.toml`, `.github/workflows/ci.yml` and `tools/roblox-types.lock.luau` from a scratch scaffold to take them. Execute itself still runs on Lute `1.0.1-nightly.20261120`.
- Verify `v0.21.0` is required. It also fails a command that a signal killed. Follow the "Migration" list under 0.21.0 in its release history: simulated text has new sizes, the newest handler of a signal runs first, and a Studio viewport frame has the size of its device.
- luau-lsp 1.71.0 refuses a table whose type leaves out an optional field that the expected type names. Annotate such a table, or the return value of a custom runner, with the exported type, as in `local change: Repin.Change = { ... }`.
- `UnitReuse.plan` finds more inputs, so some units run where a stale pass was reused before. Read [the two duties of its caller](api/checks.md#check-reuse), and add an entry or a link for each path that arrives as data. A `git` function that you supply yourself must also answer `ls-files --others`, or no unit is reused.
- `Promotion.supervise` returns exit code 137 instead of 0 when it found the stage silent. The stall reason is unchanged.
- `Repin.rewrite` throws when an entry records a `commit` and the change does not say which commit the new tag names. Set `commit` in the change.

### Find landings that passed by mistake

First look for work that never reached the remote. Before 0.57.0, a `git push` that a signal killed counted as done: the landing wrote `LANDED <lane> <commit>`, then deleted the lane's branch and worktree.
In the primary checkout, give this the queue's `results` file and any saved landing logs. It prints each commit that the remote's `main` does not contain:

```sh
git fetch origin main
awk '{ sub(/^[^\t]*\t/, "") } $1 == "LANDED" { print $3, $2 }' <log>... | while read -r commit lane; do
  git merge-base --is-ancestor "$commit" origin/main || echo "missing: $lane $commit"
done
```

Restore a missing one with `git branch <name> <commit>` and land it again. Do this soon, because Git deletes an unreferenced commit after some weeks. If Git no longer knows the commit, look for it in another clone.

A check that a signal killed could also count as a pass. The 0.57.0 [release notes](../CHANGELOG.md) list the versions and commands.
Any signal that ends the command Execute itself started has this effect, on macOS and Linux alike. Examples are an out-of-memory `KILL`, a crash such as `SEGV`, and a `TERM` from another program.
A command that starts the real work as a child is safer. When only that child dies, a shell or a tool launcher usually returns a failing exit code of its own.

The landing log never named the signal, so a false pass prints the same `passed` line as a real one. Search in this order:

1. Compare the time between `run check:` and `passed check` with that check's usual time. Do the same for `setup`, `precheck` and `groups`. A much shorter time is the main sign.
2. In logs from v0.45.0 or older, also look for a setup, group or precheck whose time equals its limit in `policy.timeout`.
3. In logs from v0.8.0 on, look for a `beforeCheck`, `beforePush` or `install` command that ran for its whole limit. It counted as a pass if it then exited with code 0.
4. For each suspect, read the result that the check itself saved. A run that was killed has no final verdict.
5. Look for the kill at that time: the kernel log for an out-of-memory kill on Linux, or a crash report on macOS.

A check can also die near its end, so a normal time does not prove a pass. Logs older than v0.35.0 have no `passed` lines.
To be certain, run setup, the check and every group on the current main commit with the new release. If they pass, no earlier false pass still hides a failure there.

### Replace the old lane modules

| Removed | Replacement |
| --- | --- |
| `Lanes.classify`, `Lanes.Observation`, `Lanes.Status` | The same names in `LaneOperations` |
| `Lanes.selectStarts`, `Lanes.runTick`, `tick-lanes.luau` | `LaneOperations.run` with the `tick` action. Its queue is one brief file per lane under `<stateDir>/queue`, with [caps and slots](api/lanes.md#dispatching-capped-lanes) in the policy. |
| `supervise-lanes.luau` | The `status` action of the product's `tools/lanes.luau` |
| `Lanes.hygiene` | `LaneHygiene.run` in `extensions/luau/lane-hygiene.luau` |
| `Lanes.land` | `Landing.command`, or `Landing.run` for one batch |
| `Lanes.Landing` | `Landing.Config` in `tools/lib/landing.luau` |

Let the workers of an old `tick-lanes` state file finish before you switch, because the two ledgers have different columns.

## 0.56.0

Run the [repin](#repin), then apply what the release changed:

- Verify `v0.20.0` is required. Since `v0.15.0`, `Scenario.walkTraversal` became a table with a `run` function. Simulated text metrics now match Studio: a missing font family at Heavy weight raises `unsupported_text_metrics`, and a few symbol widths at SemiBold and Bold are 1 to 2 pixels narrower. Update a spec expectation that measured those.
- Replace `tools/check.luau` with the scratch scaffold's file, keeping your own checks. It reads the Execute tools path from the `execute` alias, so a later repin no longer edits it. It also runs `check-links.luau` and refuses a lock that resolves one package at two revisions.
- Copy `.github/workflows/ci.yml` from a scratch scaffold if the product has no workflow that runs `lute run tools/check.luau`.
- The adopter templates moved to `templates/`. Copy from `templates/AGENTS.template.md` and its siblings.
- `tools/check-license.luau` no longer requires an `AGENTS.md` and `README.md` beside the license. Pass `--holder` for your own copyright line.
- To adopt the ecosystem starter in an existing Roblox product, scaffold with `--roblox-ecosystem` into a scratch directory and merge the parts the [ecosystem guide](../extensions/roblox/docs/ECOSYSTEM.md#start-a-project) lists.
- A contributor to Execute needs network access for the full gate, which installs the pinned libraries into a scratch project. A fork's CI passes `EXECUTE_INSTALL_TOKEN` to the gate step for that install only.
- A link to `docs/api.md#<section>` at this release must name the new page. Links pinned to an older tag still resolve.

| New page | Sections it holds, by their unchanged anchors |
| --- | --- |
| `docs/api/checks.md` | `#agent-instruction-audit`, `#attribute-access`, `#call-scanner`, `#check-reuse`, `#impacted-groups`, `#register-limit`, `#row-merge-driver`, `#scoped-checks`, `#shared-setup`, `#silent-fallbacks`, `#source-scan` |
| `docs/api/landing.md` | `#landing-decisions`, `#machine-wide-check-slots`, `#reviewed-landings-on-a-posix-host`, `#sharing-checks-across-worktrees` |
| `docs/api/lanes.md` | `#dispatching-capped-lanes`, `#lanes`, `#worker-setup` |
| `docs/api/operator.md` | `#branch-age`, `#operator-brief`, `#operator-process`, `#stall-evidence` |
| `docs/api/packages.md` | `#package-notices`, `#package-skills` |
| `docs/api/product-kit.md` | `#acceptance-and-scenario-checks`, `#agent-harness-layout`, `#feature-map`, `#landing-evidence`, `#product-checks`, `#product-kit`, `#product-seat`, `#solo-mode-in-a-product` |
| `docs/api/release.md` | `#channel-promotion`, `#join-a-background-checkout-check`, `#journal-retention`, `#read-a-release-journal-across-retained-checkouts`, `#read-files-from-a-git-revision`, `#release-outcomes`, `#release-verdicts` |
| `docs/api/roblox.md` | `#bind-prepared-place-inputs`, `#issue-one-journaled-place-publication`, `#open-cloud`, `#place-publication-evidence`, `#read-retained-place-receipts`, `#rojo-endpoint` |

Two anchors changed: `#machine-wide-check-slots-and-journal-retention` is now `docs/api/landing.md#machine-wide-check-slots` and `docs/api/release.md#journal-retention`.
Each `### Module.member` entry moved with its section.

## 0.50.0

### Harness layout and Verify v0.15.0

For a product on the kit at `v0.49.0`, set `rev` to `v0.50.0` for `execute` and to `v0.15.0` for `verify` in `pkg.luau`.
In `.config.luau`, set the aliases to `./.lpm/execute@v0.50.0` and `./.lpm/verify@v0.15.0`.
In `lint.config.luau`, change `.lpm/verify@v0.11.0/` to `.lpm/verify@v0.15.0/` in all five rule paths.
In `tools/check.luau`, change the tools path to `.lpm/execute@v0.50.0/tools/`.
Change `/blob/v0.49.0/` to `/blob/v0.50.0/` in the pinned guide links of AGENTS.md, STATE.md, OPERATOR.md and FEATURES.md.
Run `lute pkg install --vendor`, then `lute run .lpm/execute@v0.50.0/tools/package-skills.luau`.
Write `CLAUDE.md` holding the one line `@AGENTS.md`. Move anything else an existing `CLAUDE.md` holds to AGENTS.md or its owner document first.
Add the line `cold CLAUDE.md` below `root AGENTS.md` in `tools/agentic.policy`.
Replace any `.claude` line in `.gitignore` with the three lines of the [agent harness layout](api/product-kit.md#agent-harness-layout), then run `git add .claude/skills CLAUDE.md`.
Copy the “Scenario checks” section from a scratch scaffold's ACCEPTANCE.md, and move each retained live run to `.ops/evidence/<run>/`.
Run `lute run tools/check.luau`. Its `cold-context` line now ends with the charged skills folder.
The check also runs the product's specs on the new Verify. Fix a spec it fails from [Verify's release history](https://github.com/voidmeld/verify/blob/v0.15.0/CHANGELOG.md).
Commit `pkg.luau`, `pkg.lock.luau`, the pointers and the edited files together.

## 0.49.0

### Split acceptance ledger

For a product whose `tools/burndown.luau` calls `Checklist.ledger` itself, move the Execute pin and alias to this revision and repeat the install steps.
Replace `tools/burndown.luau` with the scratch scaffold's file. The seat reads a split ledger with no change.
To split, follow the Rows section of the scratch ACCEPTANCE.md and list each ledger file as `doc` in `tools/agentic.policy`.
Then run `lute run tools/burndown.luau` and `lute run tools/check.luau`.

### Feature map check

For an existing product, move the Execute pin and alias to this revision and repeat the install steps.
In `tools/check.luau`, update the pinned tools path and add the `check-features.luau` line after `check-agentic.luau`.
Add an `Acceptance rows` column to each feature table and cite every ledger ID, or pass the product's own headers as flags.
In `tools/seat.luau`, add the `checklist-host` require and the `features` reader from the scratch file.
List each pillar file as `doc` in `tools/agentic.policy`.
Run `lute run tools/check.luau` and map each row it names until it passes.

## 0.48.0

### Solo mode commands

For a product whose `tools/lanes.luau` accepts only `status`, `read` and `wait`, move the Execute pin and alias to this revision and repeat the install steps.
Update the pinned tools path in `tools/check.luau` and the pinned guide links in AGENTS.md, STATE.md and OPERATOR.md.
Replace `tools/lanes.luau` with the scratch scaffold's file, keeping the product's own slots, caps, trunk and harnesses, and copy `tools/land.luau`.
In `tools/seat.luau`, add the `mode` reader and the `retry` move from the scratch file.
Add `target tools/land.luau` to `tools/agentic.policy`, and copy the landing link from the scratch “Take the seat” row into AGENTS.md.
Copy the Implementation paragraph into STATE.md and the solo loop sentence into OPERATOR.md from the scratch documents.
Commit, push `main` to `origin` and run `lute run tools/check.luau`, then `lute run tools/lanes.luau mode`, which prints `solo`.
Land the next change with `admit`, `claim`, `land enqueue` and `tick` instead of a direct push.

## 0.47.2

### Agentic policy

For a product whose `tools/check.luau` has no `check-agentic` line, move the Execute pin and alias to this revision and repeat the install steps.
Copy `tools/agentic.policy` from the scratch scaffold. In `tools/check.luau`, update the pinned tools path and add the `check-agentic.luau` line after `check-no-any.luau`.
Replace the “Product CEO” section of AGENTS.md with the scratch “Where things are” table. Begin each dated STATE.md direction entry with `Owner:`.
Add the product's own documents, auto-loaded files and skills to the policy as the [product checks](api/product-kit.md#product-checks) describe. Fix each finding until the check passes.

## 0.47.1

### Shared Luau standards

For existing products, merge the two package pins and aliases, strict settings, `stylua.toml`, `lint.config.luau`, `tools/agentic.policy` and `tools/check.luau` from the scratch scaffold.
Keep product-specific checks and grants. Run the [product kit](api/product-kit.md#product-kit) install steps and require `lute run tools/check.luau` in AGENTS.md and CI before landing.
