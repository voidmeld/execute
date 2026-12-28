# Product kit reference

## Product kit

Run [scaffold-product.luau](../../tools/scaffold-product.luau) (`tools/lib/product-scaffold.luau`, combining [templates](../../templates) and [product files](../../templates/product)) from an Execute checkout (or installed `.lpm/execute@<rev>/tools/scaffold-product.luau <dir>`):

```sh
lute run tools/scaffold-product.luau <dir> --execute=<rev>
cd <dir> && git init -b main && rokit install && lute setup && lute pkg install --vendor
lute run .lpm/execute@<rev>/tools/package-skills.luau
lute run tools/check.luau && lute run tools/burndown.luau && lute run tools/lanes.luau mode
```

Existing repos: scaffold into a scratch dir and merge by hand. Commit lock, `CLAUDE.md`, skill pointers, and `.github/workflows/ci.yml`. Move pins with [repin](../UPGRADING.md#repin). Run `lute run tools/seat.luau` once trunk is fetched (starts in [solo mode](#solo-mode-in-a-product)). Fill in `AGENTS.md`, `STRATEGY.md`, `STATE.md`, `OPERATOR.md`, `BACKLOG.md`, `FEATURES.md`, `OWNER.md`; see [Roblox guide](../../extensions/roblox/README.md).

### Product checks

Generated [check.luau](../../templates/product/tools/check.luau) checks tracked/untracked `.luau`/`.lua` files (excluding `pkg.lock.luau`):
- [check-comments](../../tools/check-comments.luau), [check-no-any](../../tools/check-no-any.luau), [StyLua](../../templates/product/stylua.toml), [Lute lint](../../templates/product/lint.config.luau), [config.luau](../../templates/product/config.luau), `luau-lsp analyze`, `*.verify.luau` specs, [check-agentic](../../tools/check-agentic.luau) on [agentic.policy](../../templates/product/tools/agentic.policy) ([standard](../AGENTIC-STANDARD.md), 4,096-byte budget charging only the larger skills folder), [check-bloat](checks.md#bloat-check) on [bloat.policy](../../templates/product/tools/bloat.policy) (starter ceilings to tune per product), [check-features](#feature-map), [check-links](../../tools/check-links.luau), and optional `tools/place-boot.luau`.
- [product-lint.luau](../../tools/lib/product-lint.luau): audits pin aliases (`installedMount`), rule registration (`installedRules`), unused pins (`audit`), duplicate lock revisions, count baselines (`compare`), Rojo runtime roots (`rojoRuntimePaths`, `runtimeAliasAudit`, `runtimeFiles`), and Roblox type definitions (`definitions`, with optional local `fallback`).
- `--roblox-ecosystem` wires the [ecosystem libraries](../../extensions/roblox/docs/ECOSYSTEM.md#start-a-project) using [ecosystem lint.config.luau](../../extensions/roblox/ecosystem/lint.config.luau) and [rules.luau](../../extensions/roblox/ecosystem/rules.luau) ([lint rules](../../extensions/roblox/docs/ECOSYSTEM.md#lint-rules)) and routes `docs/PLACE.md`.

### Landing evidence

Generated [land.luau](../../templates/product/tools/land.luau) defaults `requireEvidence = false`. Enable it or set the `report` field of `Landing.Policy` to `Evidence.report(policy, run, fs)` ([land-evidence.luau](../../tools/lib/land-evidence.luau), `Evidence.Disk`). Validates [report summary](../helper-brief.md#report-summary) in `<reports>/<lane>.txt` and diffs `branchPrefix .. lane` against `upstream` merge-base (optional `paths` expander).

| Policy field | Role |
| --- | --- |
| `visible`, `interface`, `motion`, `exclude`, `interfaceExclude` | Luau path patterns selecting required evidence; exclusions win. |
| `motionWords`, `devices`, `interfaceDevices`, `motionDevices` | Motion keywords and required device labels (lowercase alnum/underscore). |
| `reviews` | Required nonempty `<field>: <result>` lines in first 8 lines for interface changes. |
| `dataFields`, `dataFieldsExclude` | Nonvisual Luau field diffs use base devices (except `dataFieldsExclude`). |
| `waivers` | Limits on [evidence waivers](#evidence-waivers). |

Place nonempty PNG/JPG/JPEG (with bounded device label in path) and MP4/MOV (for motion) under `<folder>/<lane>/`. Excuses in first 8 lines: `Clips: none (no motion value changed: <why>)`, `Frames: none (tooling-only: <why>)`, `Frames: none (text-only: "<text>")`. For custom diffs, call `Evidence.problem(policy, report, paths, changes, files, folder, lane?)`.

#### Evidence waivers

Optional `waivers`: `allow` (`tooling-only`, `text-only`), `toolingExclude` (patterns), `textLiterals` (verify diff only changes quoted strings, not `{expr}`, `require`, URIs, or multiline strings), `refusedLanes` (lane patterns barring frame/clip excuses).

### Acceptance and scenario checks

Keep [ACCEPTANCE.md](../../templates/ACCEPTANCE.template.md) in priority order (single table or index linking split ledger files). [burndown.luau](../../templates/product/tools/burndown.luau) and seat call [Checklist.ledger](../../tools/lib/checklist.luau) via [ChecklistHost](../../tools/lib/checklist-host.luau) (rejects malformed tables, duplicate IDs, unknown statuses, missing live citations). Live runs live under ignored `.ops/evidence/<run>/`. Direct CLI: [checklist-burndown.luau](../../tools/checklist-burndown.luau) (`--check ACCEPTANCE.md` or `[--id=<pat>] <file>...`).

#### Pinning rows to checks that run

`Checklist.pins(rows, known, baseline)` / `Host.pins(root, policy, write, rerun)` verifies scenario citations against real registrations (`files`, `calls` from [call scanner](checks.md#call-scanner), `names(file)`, `runner`, optional `reached(path)`). `pass` rows must cite runnable checks (no `new:` or mixed status); unpinned count may only decrease (`--write` lowers baseline). Use the [row merge driver](checks.md#row-merge-driver) (`merge=rows`) on ledger files.

### Feature map

[FEATURES.md](../../templates/FEATURES.template.md) (and optional `features/<pillar>.md` listed as `doc`) maps user-facing features to ledger rows. [check-features.luau](../../tools/check-features.luau) (`Checklist.featureMap`, `Checklist.featureLine`, `checklist-host.featureMap`) verifies every ledger ID is mapped, every cited ID exists, and links/`Main source` paths resolve. Supports `--id`, `--acceptance`, `--check`, `--path` flags and [split ledgers](#acceptance-and-scenario-checks).

### Solo mode in a product

Scaffolded [lanes.luau](../../templates/product/tools/lanes.luau) ([lane actions](lanes.md#dispatching-capped-lanes)) and [land.luau](../../templates/product/tools/land.luau) ([reviewed landings](landing.md#reviewed-landings-on-a-posix-host)) implement the [solo loop](../quality-loop.md#solo-mode) using `.ops/lanes`, `lane/` branches, and `<checkout>-worktrees`.

```sh
lute run tools/lanes.luau mode
lute run tools/lanes.luau admit .ops/lanes/queue/<lane>.txt
lute run tools/lanes.luau claim <lane>
lute run tools/land.luau enqueue <lane> ["release reason"]
lute run tools/lanes.luau tick && lute run tools/lanes.luau wait
```

Starts in `defaultMode = "solo"` (`mode hands` or `mode solo` overrides locally; `mode delegated` needs a secondary harness). Briefs in `.ops/lanes/queue/<lane>.txt` start with `workbench: yes|no`, `cap:`, `model:`. `claim` creates the worktree and installs packages; `tick` rebases, checks, pushes, fast-forwards primary, and removes worktree/branch. Delete `.ops/lanes/landing/<lane>.txt` after `LANDED <lane>` prints.

### Agent harness layout

`AGENTS.md` is the single instruction source (Codex/Antigravity); `CLAUDE.md` contains `@AGENTS.md` (listed as `cold`). Skills live in `.agents/skills/<name>/SKILL.md` with Claude pointers in `.claude/skills/<name>/SKILL.md` ([package skills](packages.md#package-skills), [Execute pointer](../../.claude/skills/execute-operate/SKILL.md)). `.gitignore` commits `.claude/skills/` via `!/.claude/`, `/.claude/*`, `!/.claude/skills/`. [Standard](../AGENTIC-STANDARD.md) charges only the larger skills folder.

### Product seat

Run [seat.luau](../../templates/product/tools/seat.luau) (`Seat.sources` in [product-seat.luau](../../tools/lib/product-seat.luau)) from a checkout with fetched trunk. Builds [operator brief](operator.md#operator-brief) sources (`Dispatch`, `Reports`, `Landings`, `Lanes`, `Owner`, optional `Supervisor` from `PRODUCT_SUPERVISOR_INBOX`, `Acceptance`, `Features`). Unread reports and broken sources take priority. Add [process checks](operator.md#operator-process) as needed.
