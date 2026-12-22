# Product kit reference

## Product kit

Use the [scaffold](../../tools/scaffold-product.luau) from an Execute checkout at the release tag or full commit you want to pin.
Replace the paths and revision below. For an installed copy, run `lute run .lpm/execute@<rev>/tools/scaffold-product.luau <directory>` to infer the pin.

```sh
lute run tools/scaffold-product.luau <directory> --execute=<rev>
cd <directory>
git init -b main
rokit install
lute setup
lute pkg install --vendor
lute run .lpm/execute@<rev>/tools/package-skills.luau
lute run tools/check.luau
lute run tools/burndown.luau
lute run tools/lanes.luau mode
```

The [planner](../../tools/lib/product-scaffold.luau) combines the [adopter templates](../../templates) and [product files](../../templates/product).
It creates missing files and reports every existing path it leaves alone. For an existing product repo, generate into a scratch directory first.
Merge the documents, commands, tool pins, aliases, ignore rules and pull request template by hand.
Commit the lock, `CLAUDE.md` and the skill pointers with the kit. Move a pin with the [repin command](../UPGRADING.md#repin), which also rewrites the pinned guide links.
The scaffold also writes `.github/workflows/ci.yml`, which installs the pinned tools and packages and runs `lute run tools/check.luau` on each pull request.
Once the checkout has a fetched trunk, run `lute run tools/seat.luau`. The last command prints `solo`: see [solo mode in a product](#solo-mode-in-a-product).

Fill in AGENTS.md, STRATEGY.md, STATE.md, OPERATOR.md, BACKLOG.md and FEATURES.md.
Record reserved decisions in OWNER.md. Set the product's checks, grants and release route before operating.
Follow the [Roblox guide](../../extensions/roblox/README.md) for test destinations, client checks and publication.

### Product checks

The generated [check](../../templates/product/tools/check.luau) covers tracked and untracked, non-ignored `.luau` and `.lua` files.
The generated package lock is exempt from source formatting and strict typing.
[Check-comments](../../tools/check-comments.luau) allows compiler directives, `-- lute-lint-*` rule directives, and required license notices.
[Check-no-any](../../tools/check-no-any.luau) requires `--!strict` and rejects explicit `any` and type casts.

[StyLua](../../templates/product/stylua.toml) checks tabs, width 120, `AutoPreferDouble`, input call parentheses,
no statement collapsing and sorted requires. [Lute lint](../../templates/product/lint.config.luau) loads Verify's pinned rules.

The product check reads literal aliases and requires for direct dependencies and development pins.
Each needs an alias to its installed directory, an import in maintained code and registration of every rule in `lint.config.luau`.
[Product lint](../../tools/lib/product-lint.luau) provides `installedRules(mount, disk)`. It returns sorted paths to Luau rules under `src/checks/lint-rules/` and `checks/lint-rules/`.
The disk can be the standard filesystem module or any table with its `exists` and `listDirectory` functions, the product-lint `Disk` type.
`installedMount(aliases, name, revision)` returns the matching package directory or nil and a diagnostic for an absent or mismatched alias.
Review the rules when changing a pin. Configure scope and adapter exclusions in the product.
Products with dynamic imports or command-only pins supply their own usage evidence to `product-lint.audit`. `product-lint.rojoRuntimePaths(projectJson)` extracts Rojo-mapped Roblox runtime roots (excluding vendor/package directories) and `product-lint.runtimeAliasAudit(files, read, roots)` flags Lute-only `@alias` requires (outside `@self` and `@game`) in those runtime files.

Roblox products can pass `--roblox-ecosystem` to the scaffold for a [project wired into the ecosystem libraries](../../extensions/roblox/docs/ECOSYSTEM.md#start-a-project).
Its [lint template](../../extensions/roblox/ecosystem/lint.config.luau) uses the [ecosystem rule selector](../../extensions/roblox/ecosystem/rules.luau) for [automatic registration](../../extensions/roblox/docs/ECOSYSTEM.md#lint-rules).
Without the switch the scaffold adds only Verify and Execute, and the product keeps registering reviewed rules explicitly.

The check finds the Execute tools through the `execute` alias in `.config.luau`, so the pin lives only in `pkg.luau`, the aliases and the lint paths.
It runs [check-links](../../tools/check-links.luau) after the feature check, so a broken relative link in any tracked Markdown file fails it.
When `tools/roblox-types.lock.luau` exists, files under the Rojo project's runtime paths are type-checked for Roblox instead of plain Luau.
`ProductLint.runtimeFiles(files, roots)` makes that split, and `ProductLint.definitions(lock, host)` fetches the locked definitions file once and refuses a digest that differs.
When `tools/place-boot.luau` exists the check runs it last.

For an existing corpus, use [product-lint](../../tools/lib/product-lint.luau) to compare count maps keyed by relative path and category. `compare(current, committed)` returns increases and reductions, including removed paths. Reject any increase before writing. Record reductions in the same change and compare the candidate limits with the merge base so a raised allowance cannot hide a regression.
The [Luau configuration](../../templates/product/config.luau) enables strict mode, type errors and lint errors.
After `luau-lsp analyze`, each `*.verify.luau` module must register cases on the supplied Verify harness and every case must pass.
A new checkout can run the check before it has specs. Fix the reported failure and rerun `lute run tools/check.luau`.

The check also runs [check-agentic](../../tools/check-agentic.luau) on the generated [agentic policy](../../templates/product/tools/agentic.policy), so any finding under the [agentic standard](../AGENTIC-STANDARD.md) fails it.
It then runs the [feature check](#feature-map) on the acceptance ledger and the feature map.
The policy names AGENTS.md as the root and a 4,096-byte budget. It lists `CLAUDE.md` as `cold`, the scaffolded operating documents and pull request template as `doc` and the four package skill pointers as `skill`.
An ecosystem scaffold keeps the same budget with seven skill pointers: its root table carries one extra link, to `docs/PLACE.md`, which routes the starter's files.
The pointers sit in two skills folders, and the budget is charged the larger folder only: see the [agent harness layout](#agent-harness-layout).
Each operating document and generated command is a `target`, routed from the “Where things are” table the scaffold adds to AGENTS.md.
A new product passes once the package-skills step has written the pointers. Bracketed placeholders pass the audit, and the product still fills them before operating.
List each Markdown file the product adds within reach of the root as `doc`, each auto-loaded adapter file as `cold` and each new skill pointer as `skill`.
Add a `target` and a table row for each new owner. When the filled root exceeds the budget, move detail to a linked owner.

### Landing evidence

The generated [landing command](../../templates/product/tools/land.luau) leaves `requireEvidence` off so a solo project can start without lane reports.
To enable it, set the paths, device labels and review fields in `evidence`, then set `requireEvidence = true`.
For an existing host, set the `report` field of `Landing.Policy` to `Evidence.report(policy, run, fs)` from [land-evidence](../../tools/lib/land-evidence.luau).
Supply a runner that returns stdout for `run(argv, cwd)` and raises on failure, and a disk.
The standard filesystem module is one. An adapter can supply any table of the type `Evidence.Disk`, which names the five
functions the check calls: `exists`, `type`, `readFileToString`, `listDirectory` and `metadata`.

The callback reads `<reports>/<lane>.txt` in the primary checkout and checks the [report summary](../helper-brief.md#report-summary) before reading Git.
It compares the local `branchPrefix .. lane` tip with its merge base against `upstream`, at enqueue and again during landing.
It returns the report or raises the refusal. Supply `paths(repo, names, base, tip)` to expand changed manifests into product-specific paths.
Keep the names repository-relative and preserve every relevant change.

| Policy fields | How they select evidence |
| --- | --- |
| `visible`, `interface`, `motion`, `exclude` | Lists of Luau path patterns. Any of the first three selects a path. Exclusions win. |
| `interfaceExclude` | Optional path patterns inside `interface` that are not interface changes, such as generated tokens. Such a path still needs the usual evidence when `visible` or `motion` selects it. |
| `waivers` | Optional limits on [evidence waivers](#evidence-waivers). |
| `motionWords` | Lowercase word prefixes in selected paths and added or removed lines. Separate words with spaces. The check splits camel case and punctuation. |
| `devices`, `interfaceDevices`, `motionDevices` | Require the base list plus each applicable extra list. Omit `motionDevices` to require just the usual frames and a clip for motion. |
| `reviews` | Each interface result needs one nonempty `<field>: <result>` line in the first eight lines. |
| `dataFields` | Optional interface path patterns for Luau modules. Diffs limited to simple nonvisual field declarations, forwarding assignments, blanks or comments use the base device list. |
| `dataFieldsExclude` | Optional path patterns checked first. A matching path never takes the `dataFields` exception and needs full interface evidence, so a stricter subtree can sit inside a `dataFields` pattern. |

Put nonempty files in `<folder>/<lane>/` in the primary checkout, directly or in nested folders such as
`<folder>/<lane>/phone/checkpoints/01.jpg`. Linked folders are not followed. Use lowercase alphanumeric device labels with underscores.
The path of a PNG, JPG or JPEG below `<folder>/<lane>/` must contain one distinct device label bounded by nonalphanumeric characters,
in a folder name or the filename.
Matching ignores case and accepts a hyphen in place of an underscore. A motion change also needs an MP4 or MOV.

For a motion match with no changed motion value, write `Clips: none (no motion value changed: <why>)` within the first eight lines. This excuses only the clip.
Outside interface changes, `Frames: none (tooling-only: <why>)` or `Frames: none (text-only: "<changed text>")` excuses capture.
The data-field exception allows only the tooling reason. Inspect the content and reasons during review. The check verifies file names and sizes.

#### Evidence waivers

A waiver is a `Frames: none (...)` line that the rules above accept. Without `waivers` in the policy, any lane may use both kinds on any path outside the interface.
Set `waivers` to say which waivers a project accepts. Every field is optional.

| Field | What it limits |
| --- | --- |
| `allow` | The kinds a report may use, from `tooling-only` and `text-only`. An empty list accepts none. |
| `toolingExclude` | Path patterns that a tooling-only waiver never covers. |
| `textLiterals` | When true, a text-only waiver covers a path only if every changed line differs just inside quoted text. |
| `refusedLanes` | Lane name patterns that may not waive frames, nor excuse a clip with `Clips: none`. |

A refused waiver is ignored, and the refusal names the reason and the path before the missing evidence.
The literal check compares each hunk with its quoted text removed. A changed `{expression}` inside backticks counts as code.
So do a changed `require` path, a literal that starts with a URI scheme, and a line of a string that spans several lines.
In `.luau` and `.lua` files it also reads long brackets and ignores line comments.
A binary or empty diff is never text-only. The check cannot tell shown text from an identifier in quotes, so review still reads the words.

Correct missing evidence and retry `lute run tools/land.luau enqueue <lane>` under the project's landing authority.

For a custom diff source, `Evidence.problem(policy, report, paths, changes, files, folder, lane)` returns the first evidence problem or nil.
The lane name is optional unless the policy sets `refusedLanes`.
Validate the summary separately. Supply a zero-context Git diff for `changes(selectedPaths)` and, for `files()`,
the paths of nonempty regular files relative to the evidence folder, with `/` between folder names.

### Acceptance and scenario checks

Keep the rows of [ACCEPTANCE.md](../../templates/ACCEPTANCE.template.md) in priority order, in one table or split across linked files.
Follow its scenario convention for each row.
The [burn-down](../../templates/product/tools/burndown.luau) and seat both call [Checklist.ledger](../../tools/lib/checklist.luau).
It returns rows or raises on a malformed table, duplicate ID, unknown status or missing live citations.
The burn-down exits nonzero on invalid input. Open work stays visible in the counts.

`Checklist.ledger(text)` reads the one table in `text`. It never follows a link in a file that holds a table.
Pass `{ path, text, read }` instead to allow an index: when `text` holds no table, each local Markdown link names a ledger file.
`read(path)` returns that file's text or nil. The files are read in link order, each with its own table.
The same rules cover the whole set, and an ID may appear once across all files.
Each row carries its `file` and `line`, and every failure starts with the file and line of the fault.
A link that does not resolve, or that names a file with no table, fails at the line of the link.
`Checklist.lines(label, rows)` returns one count line per ledger file and then the total. One table gives the total alone.
[Checklist-host](../../tools/lib/checklist-host.luau) reads the files. Its `burndown(ledger, rerun)` prints those lines and returns 0.
On a failure it prints the fault and the rerun command and returns 1.

The ledger names the evidence directory. A live run `<run>` is kept under `.ops/evidence/<run>/`: frames in `checkpoints/`, clips in `motion/`, inputs and measurements beside them.
A `pass:` citation uses that run name for `live=` and as the prefix of `frames=` and `clips=`.
The generated `.gitignore` ignores `.ops/`, so a run stays on the host that recorded it and is not committed.
The burn-down checks the form of a citation. It does not open the directory.

Run `lute run .lpm/execute@<rev>/tools/checklist-burndown.luau --check ACCEPTANCE.md` for the same check without the wrapper.
The [general command](../../tools/checklist-burndown.luau) still accepts `[--id=<pattern>] <file>...` for ordinary checklists.
That form counts status labels without validating evidence. Both forms count `source-pass` separately.

#### Pinning rows to checks that run

A scenario cell is only a name. `Checklist.pins(rows, known, baseline)` checks that each cited name belongs to something that runs.
Build `known` from registrations, never from a text search: a comment, a string or a design note that contains the name does not count.

```luau
local Host = require("@execute/tools/lib/checklist-host")
local process = require("@std/process")

process.exit(Host.pins(".", {
	ledger = "ACCEPTANCE.md",
	baseline = "tools/unpinned-rows.txt",
	registrations = {
		{ files = "^scenarios/(.+)%.scenario%.luau$", runner = "lute run tools/scenarios.luau" },
		{ files = "%.verify%.luau$", calls = { ".it(" }, runner = "lute run tools/check.luau" },
	},
}, process.args[2] == "--write", "lute run tools/pins.luau"))
```

| Registration field | What it declares |
| --- | --- |
| `files` | A path pattern. Its first capture is the cited name when the entry has neither `calls` nor `names`. |
| `calls` | [Call prefixes](checks.md#call-scanner) whose first argument is the name, when that argument is one plain quoted string. |
| `names(file)` | Your own reader for another format. It returns the names that the file defines. |
| `runner` | The command that evaluates them. Leave it out for a definition that nothing runs. |
| `reached(path)` | Optional. Return false for a file that the runner skips, for example one missing from its manifest. |

A row cites the names in backticks, or else each single word between commas or semicolons, up to a `new:` marker.
A `pass` row is refused when it cites no name, a name nothing runs, or a `new:` scenario that is still unbuilt.
In an ordinary checklist it is also refused when its status cell names a failure or a gap, as in `pass on desktop, phone unmeasured`, or says that it passed in any form other than a leading `pass`.
Any other row may stay unpinned, but the count of unpinned rows may only fall. The baseline file holds that count, and a missing file means zero.
`--write` in the example lowers the file after a run with no findings, and never raises it.
Set `idPattern` in the policy to read an ordinary checklist instead of the five-column ledger.

Lanes that change different rows of one table already merge cleanly under the [row merge driver](checks.md#row-merge-driver).
Register it and mark the ledger `merge=rows` when concurrent edits are the only concern.
Split the ledger when one file is too long to review or its pillars have separate owners, and mark each ledger file the same way.

### Feature map

Keep [FEATURES.md](../../templates/FEATURES.template.md) as the index, with one row per user-facing feature under its pillar.
A long pillar moves to `features/<pillar>.md`, linked from the index and listed as `doc` in `tools/agentic.policy`.
The generated check runs [check-features](../../tools/check-features.luau) on the ledger, the index and that directory.

```sh
lute run .lpm/execute@<rev>/tools/check-features.luau ACCEPTANCE.md FEATURES.md features/
```

The command reads every table whose header has an `Acceptance rows` column. It ignores other tables and extra columns.
It fails when a ledger ID appears in no feature row or a row cites an ID the ledger does not define.
It also fails when a link in a row, or a `Main source` entry, does not resolve.
Write `Main source` entries as paths from the repository root, separated by commas. Backticks and a `:line` suffix are optional.
Links resolve from their own file. `none` and unfilled bracket placeholders are skipped, so a new scaffold passes.
A row whose `Covering check` is empty, `none`, a placeholder or begins `new:` is counted as without a scenario and does not fail.
Each finding prints as file, line and fact, followed by the count line and the rerun command.
An argument ending in `/` adds the `.md` files of that directory in name order, and the directory may be absent.
A [split ledger](#acceptance-and-scenario-checks) is followed from its index.

Match a product's own headers with `--acceptance=<header>`, `--check=<header>` and one `--path=<header>` per path column.
Header names ignore case. `--id=<lua pattern>` matches other ledger IDs in the first cell of a ledger row and in each citation.
`Checklist.featureMap(ledgers, files, exists, columns)` is the pure check and `Checklist.featureLine(label, map)` formats its count line.
`checklist-host.featureMap(root, ledger, paths, columns)` reads the files under `root` and returns the same result.

### Solo mode in a product

A scaffolded product works briefs through the [solo loop](../quality-loop.md#solo-mode) with no further wiring.
The generated [lanes command](../../templates/product/tools/lanes.luau) passes every [lane action](lanes.md#dispatching-capped-lanes) to `lane-operations`.
The generated [landing command](../../templates/product/tools/land.luau) is its [reviewed landing](landing.md#reviewed-landings-on-a-posix-host).
Both share `.ops/lanes` in the primary checkout, the `lane/` branch prefix and worktrees under `<checkout>-worktrees`.
Run them from the primary checkout on `main`, with `main` pushed to `origin` and the lock and skill pointers committed.

```sh
lute run tools/lanes.luau mode
lute run tools/lanes.luau admit .ops/lanes/queue/<lane>.txt
lute run tools/lanes.luau claim <lane>
lute run tools/land.luau enqueue <lane> ["release reason"]
lute run tools/lanes.luau tick
lute run tools/lanes.luau wait
```

The lanes policy sets `defaultMode = "solo"`, so a new checkout starts in solo mode and `mode` prints it.
`mode hands` or `mode solo` records a choice in the ignored state directory, which then overrides the default on that host.
`mode delegated` fails until `tools/lanes.luau` declares a secondary harness, and the refusal names that step.
Record the chosen mode on the Implementation line of STATE.md.

Write each brief to `.ops/lanes/queue/<lane>.txt`. Its first line is `workbench: yes` or `workbench: no`.
Add a `cap:` line, a `model:` line and the assignment; `admit` prints the rule a brief breaks.
`claim` creates the lane worktree on `lane/<lane>` from `main` and runs `lute pkg install --vendor --locked` there.
Commit the change in that worktree and pass `lute run tools/check.luau` before `land enqueue`.

Each `tick` starts one landing for the queued lanes and records the result of the last one.
The landing rebases the lane onto the fetched `origin/main`, installs its packages and runs `lute run tools/check.luau` in the lane worktree.
When the check passes it pushes to `origin`, fast-forwards the primary checkout and removes the lane worktree and branch.
The landed lane's brief stays in `.ops/lanes/landing`, and no command clears that directory.
Once `tick` or `wait` has printed `LANDED <lane>`, that brief is only a record: delete `.ops/lanes/landing/<lane>.txt` by hand.
Leave the brief of a lane that is still queued or landing, because a failed landing moves it back to `.ops/lanes/doing`.
When the check fails it pushes nothing. The lane keeps its commit, worktree and claim.
`tick`, `wait` and the seat then print the failure for that lane: the check output, its log path and the rerun command.
Fix the lane in its worktree, pass the check there and enqueue it again.

Set the trunk, slots, caps and harnesses in `tools/lanes.luau`, and the check, timeout and release command in `tools/land.luau`.
The generated landing only advances the trunk, with or without a release reason.
To publish, return the product's release command from `config` when a reason is given.

### Agent harness layout

The scaffold serves Codex, Claude Code and Antigravity from one set of instructions and one set of skills.
AGENTS.md is the single source of instructions, and Codex and Antigravity load it.
Claude Code loads `CLAUDE.md`, which the scaffold writes as the one line `@AGENTS.md` to import the same file.
Put a Claude-only instruction on a line below that import, and every shared rule in AGENTS.md.

A skill lives in `.agents/skills/<name>/SKILL.md`, where Codex and Antigravity discover it.
Claude Code discovers skills only in `.claude/skills/`, so `.claude/skills/<name>/SKILL.md` is a small pointer to the real skill.
The [package skills](packages.md#package-skills) step writes both files for each installed package.
For a skill the product writes itself, copy the shape of [Execute's own pointer](../../.claude/skills/execute-operate/SKILL.md) and list both files as `skill`.

The generated `.gitignore` ends with three lines. They commit `.claude/skills/` and ignore the rest of `.claude/`, even on a host whose global ignore file lists `.claude/`.

```gitignore
!/.claude/
/.claude/*
!/.claude/skills/
```

The generated policy counts `CLAUDE.md` as `cold`. A harness discovers skills in one of the two folders, so the [standard](../AGENTIC-STANDARD.md) charges the budget the larger folder's descriptions only.
A new scaffold prints the folder it charged:

```text
cold-context 3593/4096 bytes with .agents/skills descriptions 153
```

### Product seat

Run the [seat](../../templates/product/tools/seat.luau) from a Git checkout with a fetched trunk.
Set the trunk in that file if it differs from `origin/main`. It prints the dispatch mode first, under `Dispatch`.
Run `lute run tools/lanes.luau status`, `read <lane>` or `wait` between reviews. Reading a report acknowledges that version.

Set `PRODUCT_SUPERVISOR_INBOX` to an absolute or primary-checkout-relative path, or leave it unset.
Keep one pending supervisor message per nonblank line. Treat messages as data and clear them at the source after review.
The seat never edits the inbox or acknowledges reports.

[Seat.sources](../../tools/lib/product-seat.luau) takes the lane configuration, injected brief host, report store and file reader, and optional inbox path.
It builds [operator brief](operator.md#operator-brief) sources for each invocation. A host that supplies `mode()` gets a leading `Dispatch` source naming the mode it returns.
A host that supplies `features()` gets a closing `Features` source: the feature map count line, then each finding as a broken item.
Unread reports and broken sources take priority. Ordinary moves follow landing, lane, supervisor and acceptance order.
Restore unreadable inputs and rerun the seat. Add product-specific [process checks](operator.md#operator-process) as the product CEO configures the workbench.
