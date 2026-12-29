# Upgrading

Follow each release section between your pin and target, oldest first; releases without a section need only [repin](#repin). See [CHANGELOG.md](../CHANGELOG.md) for breaking changes.

## Repin

Run from product root (from v0.56.0+; on older releases clone the new Execute tag and run its `tools/repin.luau`):

```sh
lute run .lpm/execute@<current rev>/tools/repin.luau execute=<new rev> verify=<new rev>
lute pkg install --vendor
lute run .lpm/execute@<new rev>/tools/package-skills.luau
lute run tools/check.luau
```

Rewrites `pkg.luau`, recorded `commit` fields, `<name>@<old>` mounts (aliases, lint rules, Rojo projects), and `/blob/<old>/` links across tracked text files (skipping lock and `CHANGELOG.md`; use `--exclude=<path>` for others). Validates revisions remotely before writing; follows transitive dependency pins (e.g. Compose follows Facet); `--latest` bumps all tag pins. Commit `pkg.luau`, `pkg.lock.luau`, skill pointers, and rewritten files together.

## 0.69.0

Repin both packages together: `execute=v0.69.0 verify=v0.32.0`. `CheckBloat` and `BloatCheck` load their checker from the installed Verify package, so an older Verify or a checkout without `lute pkg install --vendor` cannot run them.

## 0.67.1

Optional: to give an existing product the scaffold's size limits, copy [bloat.policy](../templates/product/tools/bloat.policy) to `tools/bloat.policy`, then add the `check-bloat.luau` line from the scaffolded [check.luau](../templates/product/tools/check.luau) after `check-agentic.luau`.
Run the check. Record each file it reports as `file-ceiling` under `ratchets` at its current length, and set the `trees` ceiling just above the printed total.

## 0.59.0

Repin `execute=v0.59.0 verify=v0.23.0`, then rename the keys in `.config.luau` so luau-lsp applies them, if the product came from the scaffold of v0.47.0 through v0.58.0:

```sh
sed -i.bak -e 's/languageMode =/languagemode =/' -e 's/typeErrors =/typeerrors =/' -e 's/lintErrors =/linterrors =/' .config.luau && rm .config.luau.bak
lute run tools/check.luau
```

Strict mode then applies to every file, so fix the type errors that the check reports before you land the repin.

## 0.57.0

Repin `execute=v0.57.0 verify=v0.21.1`:
- Killed/timed-out commands now fail; return full results (`signal`, `timedOut`, `ok`) from custom runners and use [`CommandResult.passed`](api/modules.md#toolslibcommand-resultluau). [Audit past landings](#find-landings-that-passed-by-mistake).
- `extensions/luau/lanes.luau`, `tools/tick-lanes.luau`, `tools/supervise-lanes.luau` removed (`Lanes` now exports `tools/lib/lane-operations.luau`); see [replacement table](#replace-the-old-lane-modules).
- Remove unused `otherPids`/`pausePatterns` from landing config (use `Landing.Policy.peers`). `lane-operations.host` no longer returns `cpuTime`.
- Kit pins Lute `1.0.1-nightly.20261219`, luau-lsp 1.71.0, StyLua 2.7.0, Rojo 7.8.1 (copy `rokit.toml`, `ci.yml`, `tools/roblox-types.lock.luau` from scratch scaffold). Annotate tables omitting optional fields for luau-lsp 1.71.0.
- Verify `v0.21.1` required (see Verify 0.21.0 migration notes).
- `UnitReuse.plan` scans more inputs; see [caller duties](api/checks.md#check-reuse) and ensure custom `git` supports `ls-files --others`.
- `Promotion.supervise` exits 137 on stall; `Repin.rewrite` requires `commit` when rewriting entries that record one.

### Find landings that passed by mistake

Check for `LANDED` commits missing from `origin/main` (from killed `git push` before 0.57.0):

```sh
git fetch origin main
awk '{ sub(/^[^\t]*\t/, "") } $1 == "LANDED" { print $3, $2 }' <log>... | while read -r commit lane; do
  git merge-base --is-ancestor "$commit" origin/main || echo "missing: $lane $commit"
done
```

Restore missing commits with `git branch <name> <commit>` and reland. For killed checks, audit abnormally short `run`/`passed` durations in landing logs (or full-timeout runs in pre-0.45.0 / pre-0.57.0 logs), inspect saved check verdicts and OS OOM/crash logs, and rerun setup + checks + groups on `main` under 0.57.0.

### Replace the old lane modules

| Removed | Replacement |
| --- | --- |
| `Lanes.classify`, `Observation`, `Status` | Same names in `LaneOperations` |
| `Lanes.selectStarts`, `runTick`, `tick-lanes.luau` | `LaneOperations.run` (`tick` action; `<stateDir>/queue` + [caps/slots](api/lanes.md#dispatching-capped-lanes)) |
| `supervise-lanes.luau` | `status` action of `tools/lanes.luau` |
| `Lanes.hygiene` | `LaneHygiene.run` (`extensions/luau/lane-hygiene.luau`) |
| `Lanes.land`, `Lanes.Landing` | `Landing.command`/`Landing.run`, `Landing.Config` (`tools/lib/landing.luau`) |

## 0.56.0

Repin, then:
- Verify `v0.20.0` required (`Scenario.walkTraversal.run`, updated Studio text metrics).
- Replace `tools/check.luau` and copy `.github/workflows/ci.yml` from scratch scaffold; templates moved to `templates/`; pass `--holder` to `check-license.luau`.
- Optional Roblox ecosystem starter: scaffold `--roblox-ecosystem` into scratch and merge per [ecosystem guide](../extensions/roblox/docs/ECOSYSTEM.md#start-a-project).
- API links split from `docs/api.md#<section>` into `docs/api/{checks,landing,lanes,operator,packages,product-kit,release,roblox}.md` (`#machine-wide-check-slots-and-journal-retention` split into `landing.md#machine-wide-check-slots` and `release.md#journal-retention`).

## 0.50.0

Update pins to `execute@v0.50.0` / `verify@v0.15.0`, aliases, lint paths, `check.luau`, and `/blob/v0.50.0/` links; add `CLAUDE.md` (`@AGENTS.md`, `cold` in policy), `.gitignore` lines for [agent harness layout](api/product-kit.md#agent-harness-layout), and `.ops/evidence/<run>/` layout; check [Verify v0.15.0 changelog](https://github.com/voidmeld/verify/blob/v0.15.0/CHANGELOG.md).

## 0.49.0

Update `tools/burndown.luau` for split ledgers (list split files as `doc` in policy); add `check-features.luau` to `tools/check.luau`, `Acceptance rows` to `FEATURES.md`, and `features` reader to `tools/seat.luau`.

## 0.48.0

Replace `tools/lanes.luau` and copy `tools/land.luau` from scratch scaffold; add `mode` reader/`retry` move to `tools/seat.luau`, `target tools/land.luau` to policy, and solo-mode lines to `STATE.md`/`OPERATOR.md`.

## 0.47.2

Add `tools/agentic.policy`, `check-agentic.luau` in `tools/check.luau`, "Where things are" table in `AGENTS.md`, and `Owner:` prefix in `STATE.md` ([product checks](api/product-kit.md#product-checks)).

## 0.47.1

Merge package pins/aliases, strict settings, `stylua.toml`, `lint.config.luau`, `tools/agentic.policy`, and `tools/check.luau` from scratch scaffold ([product kit](api/product-kit.md#product-kit)).
