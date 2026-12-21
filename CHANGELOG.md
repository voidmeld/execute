# Release history

The repository tags identify each released revision. Run `git tag --list 'v*' --sort=-version:refname` to list them.
To inspect changes between two tags, run `git log --first-parent --oneline <older-tag>..<newer-tag>`.

## 0.55.2

- Allow `-- lute-lint-*` tool directives in `tools/check-comments.luau`, matching Verify's `source_directives` lint rule.
- Support user-owned universes in `OpenCloud.destinationVisibility` and `OpenCloud.publish` via mutually exclusive `userId` / `creatorType = "user"` policy fields while preserving strict group-owned enforcement.
- Add `rojoRuntimePaths` and `runtimeAliasAudit` to `tools/lib/product-lint.luau` and wire them into `templates/product/tools/check.luau` to reject Lute-only `@alias` requires in Rojo-mapped Roblox runtime code.

## 0.55.1

- Luau check reuse follows transitive imports even when an earlier string literal names the same module. Editing a nested dependency now reruns the affected check.

## 0.55.0

- `land-evidence` counts frames and clips in nested run folders, exports a narrow `Evidence.Disk` type (passing `fs` still works) and takes an optional `dataFieldsExclude` list so nested interface folders still need evidence.
- `ops-slots` `reserve(name, first, last)` takes any free slot in a range; a waiter blocks only the slots it can use, so a priority slot stays free for priority work.

## 0.54.0

- The product landing template can require evidence for visible changes through `@execute/tools/lib/land-evidence` in the existing report callback: choose paths, devices, motion indicators and review fields, and it checks distinctly labeled frames and clips against the branch diff. Capture requirements stay off by default.
- The shared report reader rejects extra verdict text and duplicate summary fields. Reports need one verdict line and each summary field once.
- `tools/scaffold-product.luau --roblox-ecosystem` selects a lint config that registers rules from the project's direct and development pins, so a pin update brings its new lint rules without registering each file. An existing project scaffolds into a scratch directory and merges `tools/land.luau` and `lint.config.luau`.

## 0.53.0

- `tools/lib/product-lint` checks a consumer's pins, aliases, dependency imports and explicit lint rule registration, and compares migration counts. It belongs to the optional ecosystem layer of the Roblox extension.

## 0.52.0

- The library roles move from the general adopter template to the Roblox extension, since Execute serves any software project. `AGENTS.template.md` no longer names any library. The new [Voidmeld ecosystem](extensions/roblox/docs/ECOSYSTEM.md) page presents those libraries as an optional add-on for Roblox products, with the table of what each owns and the boundary between a Compose design and a Generate brief. `docs/ecosystem.md` is removed.

## 0.51.0

- The adopter `AGENTS.template.md` has an "Ecosystem libraries" section: stay thin over the libraries, fix friction upstream, and a Compose design places content by semantic asset ID while Generate makes and delivers it. A new ecosystem libraries page, moved in 0.52.0, names what Compose, Facet, Play, Generate, Verify and Execute each own and sets the boundary between a design and a brief.

## 0.50.0

- The agentic standard counts skill descriptions per skills folder and charges the budget the largest folder only. No harness loads both `.agents/skills` and `.claude/skills`, so a skill and its pointer were charged twice before. `check-agentic.luau` prints the folder it charged.
- Execute depends on Verify `v0.15.0`, which implements that rule. The product kit pins the same release in `pkg.luau`, `.config.luau` and `lint.config.luau`; both pinned `v0.11.0` before.
- A scaffolded product gets `CLAUDE.md` holding the one line `@AGENTS.md`, listed as `cold`, and `.gitignore` lines that commit `.claude/skills/` where a global ignore file lists `.claude/`. The [agent harness layout](docs/api/product-kit.md#agent-harness-layout) gives the steps from `v0.49.0`.
- ACCEPTANCE.md names the evidence directory: each live run is kept under `.ops/evidence/<run>/` with `checkpoints/` and `motion/`, and the `pass:` citation uses that run name.
- The API reference states that no command clears landed briefs from `.ops/lanes/landing` and when to delete one by hand.
- Execute's own `CLAUDE.md` is the `@AGENTS.md` import, and its `.gitignore` re-includes `.claude/` before ignoring its contents.

## 0.49.0

- `check-features.luau` checks a feature map against the acceptance ledger. It fails on an acceptance row with no feature, an unknown cited ID or a broken path or link, and counts features without a scenario. Headers and ID patterns are flags.
- FEATURES.md gains an `Acceptance rows` column and optional `features/<pillar>.md` files. A scaffolded `lute run tools/check.luau` runs the check, and the product seat lists its findings.
- The acceptance ledger may be an `ACCEPTANCE.md` index that links ledger files. `Checklist.ledger` validates the whole set in link order, and the burn-down prints a line per file and the total.
- Ledger failures start with the file and line, and the burn-down prints the rerun command. The row merge driver already merges concurrent edits to different rows of one table.

## 0.48.0

- A scaffolded product runs solo mode as shipped. `lute run tools/lanes.luau` takes every lane action, and the new `tools/land.luau` lands a claimed lane only when `lute run tools/check.luau` passes on it.
- `policy.defaultMode` names the dispatch mode of a queue with no recorded setting. The product kit commits `solo` and refuses `mode delegated` until a secondary harness is declared.
- The product seat prints the dispatch mode. STATE.md records the implementation policy, and OPERATOR.md and STATE.md link the solo loop.

## 0.47.2

- Scaffold `tools/agentic.policy` for product repos and run the agentic standard check from `lute run tools/check.luau`. A new product passes after the documented install steps.
- The generated AGENTS.md routes each task through a “Where things are” table. STATE.md direction entries name the owner so a dated entry passes.

## 0.47.1

- Scaffold `lute run tools/check.luau` for product repos. It enforces strict Luau, comment and type rules, StyLua formatting, Verify lint rules, type analysis and product specs.

## 0.47.0

- Scaffold a product repo for Roblox experiences with shared operating documents, pinned tools, a lanes example and an acceptance ledger.
- Check live scenario, checkpoint frame and motion clip citations before counting a ledger pass. Checklist totals now separate `source-pass`.
- Seat the product CEO from unread reports, landings, lanes, owner decisions, an optional supervisor inbox and the ledger.

## 0.46.1

- `lanes continue` prints `QUEUED continuation for <lane>` after reading the saved request back, and fails when nothing was recorded.
- The tier guide says what 0.46.0 got wrong: tiers map to a harness's large, mid and small current models and stay in step across harnesses. They are not one model at three efforts.

## 0.46.0

- Hold new helper work for overdue reports. Read them with `lanes read`, and use `lanes wait --block` for the next result.
- Offer slots in rank order across both pools, with continuations first on ties. Space starts one minute apart by default and give busy landings and releases priority. Show the last five landing times.
- Run isolated screens at enqueue and again against the fetched trunk. Log check load and retry an isolated timeout or typechecker limit once under pressure.
- Share clean-tree check passes across helper, batch and release worktrees with `check-runner`. Batch logs count hits and misses.
- Raise the Antigravity light default from Gemini 3.5 Flash Lite to Gemini 4 Carbon. Map tiers to the current model generation and choose effort by task.

## 0.44.0

POSIX landing hosts can opt into per-lane checks with `policy.precheck`. Each lane runs its commands on the fetched trunk in a shared slot. A failing lane gets its own failure record immediately, and the passing lanes continue through the full batch checks in queue order.

## 0.43.1

Keep the fetched trunk revision stable when another fetch rewrites `FETCH_HEAD` during a landing batch.

## 0.43.0

A queued entry whose release reason names a fix runs its landing checks alone ahead of ordinary entries, so an unrelated failure cannot delay it during batch bisection.
