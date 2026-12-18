# API reference

This reference describes the public API of each Luau module, including what each call accepts,
what it returns, and how it can fail. The public-surface check requires an entry here for every
exported member and type.

| Task | Reference |
| --- | --- |
| Start a product repo, work it in solo mode and check live evidence | [Product kit](#product-kit), [landing evidence](#landing-evidence) |
| Check a feature map against the acceptance ledger, or split the ledger across files | [Feature map](#feature-map) |
| Find calls, arguments, and member references in Luau source | [Call scanner](#call-scanner) |
| Queue, watch and land parallel worktrees | [Lanes](#lanes) |
| Publish a Roblox place version, check an Open Cloud key's scopes first, or read a data store entry | [Open Cloud](#open-cloud) |
| Reopen a Studio place already synced to its Rojo server, with no panel clicks | [Rojo endpoint](#rojo-endpoint) |
| Choose which checks to run for changed files | [Scoped checks](#scoped-checks) |
| Check that the modules you ship fit within the compiler's register limit | [Register limit](#register-limit) |
| Compare silent fallbacks with a reviewed allowlist | [Silent fallbacks](#silent-fallbacks) |
| List source files and match findings against an allowlist | [Source scan](#source-scan) |
| Prepare an isolated checkout | [Worker setup](#worker-setup) |
| Merge Markdown tables row by row when branches change different rows | [Row merge driver](#row-merge-driver) |

## Product kit

Use the [scaffold](../tools/scaffold-product.luau) from an Execute checkout at the release tag or full commit you want to pin.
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

The [planner](../tools/lib/product-scaffold.luau) combines the root templates and [product files](../templates/product).
It creates missing files and reports every existing path it leaves alone. For an existing product repo, generate into a scratch directory first.
Merge the documents, commands, tool pins, aliases, ignore rules and pull request template by hand.
Commit the lock, `CLAUDE.md` and the skill pointers with the kit. After a pin change, repeat the install and check the pinned guide links.
Once the checkout has a fetched trunk, run `lute run tools/seat.luau`. The last command prints `solo`: see [solo mode in a product](#solo-mode-in-a-product).

Fill in AGENTS.md, STRATEGY.md, STATE.md, OPERATOR.md, BACKLOG.md and FEATURES.md.
Record reserved decisions in OWNER.md. Set the product's checks, grants and release route before operating.
Follow the [Roblox guide](../extensions/roblox/README.md) for test destinations, client checks and publication.

### Product checks

The generated [check](../templates/product/tools/check.luau) covers tracked and untracked, non-ignored `.luau` and `.lua` files.
The generated package lock is exempt from source formatting and strict typing.
[Check-comments](../tools/check-comments.luau) allows compiler directives, `-- lute-lint-*` rule directives, and required license notices.
[Check-no-any](../tools/check-no-any.luau) requires `--!strict` and rejects explicit `any` and type casts.

[StyLua](../templates/product/stylua.toml) checks tabs, width 120, `AutoPreferDouble`, input call parentheses,
no statement collapsing and sorted requires. [Lute lint](../templates/product/lint.config.luau) loads Verify's pinned rules.

The product check reads literal aliases and requires for direct dependencies and development pins.
Each needs an alias to its installed directory, an import in maintained code and registration of every rule in `lint.config.luau`.
[Product lint](../tools/lib/product-lint.luau) provides `installedRules(mount, disk)`. It returns sorted paths to Luau rules under `src/checks/lint-rules/` and `checks/lint-rules/`.
The disk can be the standard filesystem module or any table with its `exists` and `listDirectory` functions, the product-lint `Disk` type.
`installedMount(aliases, name, revision)` returns the matching package directory or nil and a diagnostic for an absent or mismatched alias.
Review the rules when changing a pin. Configure scope and adapter exclusions in the product.
Products with dynamic imports or command-only pins supply their own usage evidence to `product-lint.audit`. `product-lint.rojoRuntimePaths(projectJson)` extracts Rojo-mapped Roblox runtime roots (excluding vendor/package directories) and `product-lint.runtimeAliasAudit(files, read, roots)` flags Lute-only `@alias` requires (outside `@self` and `@game`) in those runtime files.

Roblox products can pass `--roblox-ecosystem` to the scaffold for [automatic registration](../extensions/roblox/docs/ECOSYSTEM.md#lint-rules).
The optional [lint template](../extensions/roblox/ecosystem/lint.config.luau) uses the [ecosystem rule selector](../extensions/roblox/ecosystem/rules.luau).
The switch adds no dependencies. Without it, keep registering reviewed rules explicitly.

For an existing corpus, use [product-lint](../tools/lib/product-lint.luau) to compare count maps keyed by relative path and category. `compare(current, committed)` returns increases and reductions, including removed paths. Reject any increase before writing. Record reductions in the same change and compare the candidate limits with the merge base so a raised allowance cannot hide a regression.
The [Luau configuration](../templates/product/config.luau) enables strict mode, type errors and lint errors.
After `luau-lsp analyze`, each `*.verify.luau` module must register cases on the supplied Verify harness and every case must pass.
A new checkout can run the check before it has specs. Fix the reported failure and rerun `lute run tools/check.luau`.

The check also runs [check-agentic](../tools/check-agentic.luau) on the generated [agentic policy](../templates/product/tools/agentic.policy), so any finding under the [agentic standard](AGENTIC-STANDARD.md) fails it.
It then runs the [feature check](#feature-map) on the acceptance ledger and the feature map.
The policy names AGENTS.md as the root and a 4,096-byte budget. It lists `CLAUDE.md` as `cold`, the scaffolded operating documents and pull request template as `doc` and the four package skill pointers as `skill`.
The pointers sit in two skills folders, and the budget is charged the larger folder only: see the [agent harness layout](#agent-harness-layout).
Each operating document and generated command is a `target`, routed from the “Where things are” table the scaffold adds to AGENTS.md.
A new product passes once the package-skills step has written the pointers. Bracketed placeholders pass the audit, and the product still fills them before operating.
List each Markdown file the product adds within reach of the root as `doc`, each auto-loaded adapter file as `cold` and each new skill pointer as `skill`.
Add a `target` and a table row for each new owner. When the filled root exceeds the budget, move detail to a linked owner.

- [ ] For existing products, merge the two package pins and aliases, strict settings, `stylua.toml`, `lint.config.luau`, `tools/agentic.policy` and `tools/check.luau` from the scratch scaffold.
  Keep product-specific checks and grants. Run the install steps above and require `lute run tools/check.luau` in AGENTS.md and CI before landing.
- [ ] For a product whose `tools/check.luau` has no `check-agentic` line, move the Execute pin and alias to this revision and repeat the install steps.
  Copy `tools/agentic.policy` from the scratch scaffold. In `tools/check.luau`, update the pinned tools path and add the `check-agentic.luau` line after `check-no-any.luau`.
  Replace the “Product CEO” section of AGENTS.md with the scratch “Where things are” table. Begin each dated STATE.md direction entry with `Owner:`.
  Add the product's own documents, auto-loaded files and skills to the policy as described above. Fix each finding until the check passes.

### Landing evidence

The generated [landing command](../templates/product/tools/land.luau) leaves `requireEvidence` off so a solo project can start without lane reports.
To enable it, set the paths, device labels and review fields in `evidence`, then set `requireEvidence = true`.
For an existing host, set `Landing.Policy.report` to `Evidence.report(policy, run, fs)` from [land-evidence](../tools/lib/land-evidence.luau).
Supply a runner that returns stdout for `run(argv, cwd)` and raises on failure, and a disk.
The standard filesystem module is one. An adapter can supply any table of the type `Evidence.Disk`, which names the five
functions the check calls: `exists`, `type`, `readFileToString`, `listDirectory` and `metadata`.

The callback reads `<reports>/<lane>.txt` in the primary checkout and checks the [report summary](helper-brief.md#report-summary) before reading Git.
It compares the local `branchPrefix .. lane` tip with its merge base against `upstream`, at enqueue and again during landing.
It returns the report or raises the refusal. Supply `paths(repo, names, base, tip)` to expand changed manifests into product-specific paths.
Keep the names repository-relative and preserve every relevant change.

| Policy fields | How they select evidence |
| --- | --- |
| `visible`, `interface`, `motion`, `exclude` | Lists of Luau path patterns. Any of the first three selects a path. Exclusions win. |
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
Correct missing evidence and retry `lute run tools/land.luau enqueue <lane>` under the project's landing authority.

For a custom diff source, `Evidence.problem(policy, report, paths, changes, files, folder)` returns the first evidence problem or nil.
Validate the summary separately. Supply a zero-context Git diff for `changes(selectedPaths)` and, for `files()`,
the paths of nonempty regular files relative to the evidence folder, with `/` between folder names.

### Acceptance and scenario checks

Keep the rows of [ACCEPTANCE.md](../ACCEPTANCE.template.md) in priority order, in one table or split across linked files.
Follow its scenario convention for each row.
The [burn-down](../templates/product/tools/burndown.luau) and seat both call [Checklist.ledger](../tools/lib/checklist.luau).
It returns rows or raises on a malformed table, duplicate ID, unknown status or missing live citations.
The burn-down exits nonzero on invalid input. Open work stays visible in the counts.

`Checklist.ledger(text)` reads the one table in `text`. It never follows a link in a file that holds a table.
Pass `{ path, text, read }` instead to allow an index: when `text` holds no table, each local Markdown link names a ledger file.
`read(path)` returns that file's text or nil. The files are read in link order, each with its own table.
The same rules cover the whole set, and an ID may appear once across all files.
Each row carries its `file` and `line`, and every failure starts with the file and line of the fault.
A link that does not resolve, or that names a file with no table, fails at the line of the link.
`Checklist.lines(label, rows)` returns one count line per ledger file and then the total. One table gives the total alone.
[Checklist-host](../tools/lib/checklist-host.luau) reads the files. Its `burndown(ledger, rerun)` prints those lines and returns 0.
On a failure it prints the fault and the rerun command and returns 1.

The ledger names the evidence directory. A live run `<run>` is kept under `.ops/evidence/<run>/`: frames in `checkpoints/`, clips in `motion/`, inputs and measurements beside them.
A `pass:` citation uses that run name for `live=` and as the prefix of `frames=` and `clips=`.
The generated `.gitignore` ignores `.ops/`, so a run stays on the host that recorded it and is not committed.
The burn-down checks the form of a citation. It does not open the directory.

Run `lute run .lpm/execute@<rev>/tools/checklist-burndown.luau --check ACCEPTANCE.md` for the same check without the wrapper.
The [general command](../tools/checklist-burndown.luau) still accepts `[--id=<pattern>] <file>...` for ordinary checklists.
That form counts status labels without validating evidence. Both forms count `source-pass` separately.

Lanes that change different rows of one table already merge cleanly under the [row merge driver](#row-merge-driver).
Register it and mark the ledger `merge=rows` when concurrent edits are the only concern.
Split the ledger when one file is too long to review or its pillars have separate owners, and mark each ledger file the same way.

- [ ] For a product whose `tools/burndown.luau` calls `Checklist.ledger` itself, move the Execute pin and alias to this revision and repeat the install steps.
  Replace `tools/burndown.luau` with the scratch scaffold's file. The seat reads a split ledger with no change.
  To split, follow the Rows section of the scratch ACCEPTANCE.md and list each ledger file as `doc` in `tools/agentic.policy`.
  Then run `lute run tools/burndown.luau` and `lute run tools/check.luau`.

### Feature map

Keep [FEATURES.md](../FEATURES.template.md) as the index, with one row per user-facing feature under its pillar.
A long pillar moves to `features/<pillar>.md`, linked from the index and listed as `doc` in `tools/agentic.policy`.
The generated check runs [check-features](../tools/check-features.luau) on the ledger, the index and that directory.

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

- [ ] For an existing product, move the Execute pin and alias to this revision and repeat the install steps.
  In `tools/check.luau`, update the pinned tools path and add the `check-features.luau` line after `check-agentic.luau`.
  Add an `Acceptance rows` column to each feature table and cite every ledger ID, or pass the product's own headers as flags.
  In `tools/seat.luau`, add the `checklist-host` require and the `features` reader from the scratch file.
  List each pillar file as `doc` in `tools/agentic.policy`.
  Run `lute run tools/check.luau` and map each row it names until it passes.

### Solo mode in a product

A scaffolded product works briefs through the [solo loop](quality-loop.md#solo-mode) with no further wiring.
The generated [lanes command](../templates/product/tools/lanes.luau) passes every [lane action](#dispatching-capped-lanes) to `lane-operations`.
The generated [landing command](../templates/product/tools/land.luau) is its [reviewed landing](#reviewed-landings-on-a-posix-host).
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

- [ ] For a product whose `tools/lanes.luau` accepts only `status`, `read` and `wait`, move the Execute pin and alias to this revision and repeat the install steps.
  Update the pinned tools path in `tools/check.luau` and the pinned guide links in AGENTS.md, STATE.md and OPERATOR.md.
  Replace `tools/lanes.luau` with the scratch scaffold's file, keeping the product's own slots, caps, trunk and harnesses, and copy `tools/land.luau`.
  In `tools/seat.luau`, add the `mode` reader and the `retry` move from the scratch file.
  Add `target tools/land.luau` to `tools/agentic.policy`, and copy the landing link from the scratch “Take the seat” row into AGENTS.md.
  Copy the Implementation paragraph into STATE.md and the solo loop sentence into OPERATOR.md from the scratch documents.
  Commit, push `main` to `origin` and run `lute run tools/check.luau`, then `lute run tools/lanes.luau mode`, which prints `solo`.
  Land the next change with `admit`, `claim`, `land enqueue` and `tick` instead of a direct push.

### Agent harness layout

The scaffold serves Codex, Claude Code and Antigravity from one set of instructions and one set of skills.
AGENTS.md is the single source of instructions, and Codex and Antigravity load it.
Claude Code loads `CLAUDE.md`, which the scaffold writes as the one line `@AGENTS.md` to import the same file.
Put a Claude-only instruction on a line below that import, and every shared rule in AGENTS.md.

A skill lives in `.agents/skills/<name>/SKILL.md`, where Codex and Antigravity discover it.
Claude Code discovers skills only in `.claude/skills/`, so `.claude/skills/<name>/SKILL.md` is a small pointer to the real skill.
The [package skills](#package-skills) step writes both files for each installed package.
For a skill the product writes itself, copy the shape of [Execute's own pointer](../.claude/skills/execute-operate/SKILL.md) and list both files as `skill`.

The generated `.gitignore` ends with three lines. They commit `.claude/skills/` and ignore the rest of `.claude/`, even on a host whose global ignore file lists `.claude/`.

```gitignore
!/.claude/
/.claude/*
!/.claude/skills/
```

The generated policy counts `CLAUDE.md` as `cold`. A harness discovers skills in one of the two folders, so the [standard](AGENTIC-STANDARD.md) charges the budget the larger folder's descriptions only.
A new scaffold prints the folder it charged:

```text
cold-context 3593/4096 bytes with .agents/skills descriptions 153
```

- [ ] For a product on the kit at `v0.49.0`, set `rev` to `v0.50.0` for `execute` and to `v0.15.0` for `verify` in `pkg.luau`.
  In `.config.luau`, set the aliases to `./.lpm/execute@v0.50.0` and `./.lpm/verify@v0.15.0`.
  In `lint.config.luau`, change `.lpm/verify@v0.11.0/` to `.lpm/verify@v0.15.0/` in all five rule paths.
  In `tools/check.luau`, change the tools path to `.lpm/execute@v0.50.0/tools/`.
  Change `/blob/v0.49.0/` to `/blob/v0.50.0/` in the pinned guide links of AGENTS.md, STATE.md, OPERATOR.md and FEATURES.md.
  Run `lute pkg install --vendor`, then `lute run .lpm/execute@v0.50.0/tools/package-skills.luau`.
  Write `CLAUDE.md` holding the one line `@AGENTS.md`. Move anything else an existing `CLAUDE.md` holds to AGENTS.md or its owner document first.
  Add the line `cold CLAUDE.md` below `root AGENTS.md` in `tools/agentic.policy`.
  Replace any `.claude` line in `.gitignore` with the three lines above, then run `git add .claude/skills CLAUDE.md`.
  Copy the “Scenario checks” section from a scratch scaffold's ACCEPTANCE.md, and move each retained live run to `.ops/evidence/<run>/`.
  Run `lute run tools/check.luau`. Its `cold-context` line now ends with the charged skills folder.
  The check also runs the product's specs on the new Verify. Fix a spec it fails from [Verify's release history](https://github.com/voidmeld/verify/blob/v0.15.0/CHANGELOG.md).
  Commit `pkg.luau`, `pkg.lock.luau`, the pointers and the edited files together.

### Product seat

Run the [seat](../templates/product/tools/seat.luau) from a Git checkout with a fetched trunk.
Set the trunk in that file if it differs from `origin/main`. It prints the dispatch mode first, under `Dispatch`.
Run `lute run tools/lanes.luau status`, `read <lane>` or `wait` between reviews. Reading a report acknowledges that version.

Set `PRODUCT_SUPERVISOR_INBOX` to an absolute or primary-checkout-relative path, or leave it unset.
Keep one pending supervisor message per nonblank line. Treat messages as data and clear them at the source after review.
The seat never edits the inbox or acknowledges reports.

[Seat.sources](../tools/lib/product-seat.luau) takes the lane configuration, injected brief host, report store and file reader, and optional inbox path.
It builds [operator brief](#operator-brief) sources for each invocation. A host that supplies `mode()` gets a leading `Dispatch` source naming the mode it returns.
A host that supplies `features()` gets a closing `Features` source: the feature map count line, then each finding as a broken item.
Unread reports and broken sources take priority. Ordinary moves follow landing, lane, supervisor and acceptance order.
Restore unreadable inputs and rerun the seat. Add product-specific [process checks](#operator-process) as the product CEO configures the workbench.

## Package notices

From the consumer root, run this after `lute pkg install --vendor`:

```sh
lute run .lpm/execute@<commit>/tools/package-notices.luau build/ThirdPartyNotices.luau
```

The generated module returns a table keyed by the package keys in `pkg.lock.luau`, including dev and transitive packages.
Each entry has `name`, the locked `version` (tag or commit), `license` (the manifest ID), `licenseText` and `thirdPartyNotices`.
Local path packages use their declared version. Notices named `THIRD_PARTY_NOTICES` with or without an extension are keyed by file path.
The tool reads the pinned package root in the Loom store and its content root, so a source-only mount can still carry root notices.
An absent license file or ID fails the step. Keep the generated file alongside your build outputs.

Repeat the command with `--check` to fail if the generated file differs from the installed pins.
Pass Rojo project filenames after `--check` to also verify that each mounts the module under `ReplicatedStorage.ThirdPartyNotices`.
The project check rejects unlocked `.lpm` package mounts. For a top-level mirror with one directory per dependency alias, pass `--mirror <directory>` before the filenames.

## Shared setup

The examples use the `execute` alias from the [package install instructions](../README.md#optional-package-install).

### Package skills

Run `lute run .lpm/execute@<commit>/tools/package-skills.luau` from the consumer root after installing packages.
It reads every package in `pkg.lock.luau`, including transitive dependencies. It discovers both `.agents/skills/*/SKILL.md` and `skills/*/SKILL.md` at each pinned repository root. Within a package, the first layout wins when both contain the same skill.
It writes a portable `<package>-<skill>` pointer into both repository skill directories, adding the package prefix only if needed. [Codex](https://learn.chatgpt.com/docs/build-skills) and [Antigravity](https://antigravity.google/docs/skills/) use `.agents/skills`. [Claude](https://code.claude.com/docs/en/skills) uses `.claude/skills`.

Run it again to update pins and delete retired pointers. It preserves hand-authored skills and other files in the same directory.
If two versions publish the same skill, the direct dependency takes precedence. Resolve other name collisions before installing.
When a package republishes another installed package's namesake guide with matching frontmatter, the catalog keeps the owning package's copy.
Use `--check` to report drift without writing files. Commit the generated pointers with the lock.

```luau
local CallScanner = require("@execute/extensions/luau/call-scanner")
local Lanes = require("@execute/extensions/luau/lanes")
local OpenCloud = require("@execute/extensions/roblox/open-cloud")
local RojoEndpoint = require("@execute/extensions/roblox/rojo-endpoint")
local ScopedChecks = require("@execute/extensions/luau/scoped-checks")
local RegisterLimit = require("@execute/extensions/luau/register-limit")
local SilentFallbacks = require("@execute/extensions/luau/silent-fallbacks")
local SourceScan = require("@execute/extensions/luau/source-scan")
local WorkerSetup = require("@execute/extensions/luau/worker-setup")
```

Your code supplies the configuration and any functions that work with Git, the filesystem, the clock,
or other processes. Before calling those functions, check what your project allows.
Each type in a signature belongs to that module. A `CommandResult` contains `exitcode`, `stdout`, and `stderr`.

Inspect each call's verdict or result before you continue. If a host function throws an error, it reaches
the caller unless the entry below says the module catches it. An invalid Luau pattern can also raise an error.
Selecting checks only lists them. Your code runs them separately.

For a complete example, run `lute run examples/scoped-checks.luau` in the Execute source checkout.
You'll also find a specification alongside each module there.

## Call scanner

The scanner works on the source text without parsing Luau. It skips quoted strings, long brackets, and
comments. Positions count bytes from the start of the source, with the first byte at position 1.

To find calls, pass `findCalls` a prefix such as `:Mark(`. The prefix consists of `:` or `.`, the name, and `(`.
For each call, you get its `start` and `stop` positions and the text of each top-level argument.
The scanner skips function declarations with that name.

To find uses of `.name`, call `findReferences`. It skips declarations and operands of type queries.
Use `wholeCall` to get the arguments when the entire expression is a single call.
Your code decides what to do with the matches.

```luau
for _, call in CallScanner.findCalls(source, ":Mark(") do
	local line = CallScanner.lineOf(source, call.start)
end
```

In the Execute source checkout, see `extensions/luau/call-scanner.verify.luau` for the executable specification.

This module exports the type `CallScanner.Call`.

### `CallScanner.skipQuoted`

`skipQuoted(source: string, index: number) -> number`

Starting at the opening quote at `index`, `skipQuoted` returns the position just after the closing quote.
If the string never closes, it returns the position just past the end of the source.

### `CallScanner.skipLong`

`skipLong(source: string, index: number) -> number?`

If a long bracket starts at `index`, `skipLong` returns the position just after the bracketed text.
Otherwise it returns `nil`.

### `CallScanner.skipComment`

`skipComment(source: string, index: number) -> number`

`skipComment` returns the position just after the line or block comment that starts at `index`.

### `CallScanner.literalBytes`

`literalBytes(body: string) -> number`

`literalBytes` counts the bytes in the string after interpreting the escape sequences in `body`.

### `CallScanner.splitTop`

`splitTop(text: string) -> { string }`

`splitTop` splits the arguments at commas outside quotes and brackets. For example, the comma in `f(a, b)` stays inside that argument.

### `CallScanner.topLevel`

`topLevel(expression: string) -> string`

`topLevel` keeps the top-level operators, drops nested text, and replaces each top-level quoted string with `S`.

### `CallScanner.wholeCall`

`wholeCall(expression: string, prefix: string) -> { string }?`

If the whole expression is one call beginning with `prefix`, the function returns the text of each argument.
Otherwise it returns `nil`.

### `CallScanner.functionDefinitions`

`functionDefinitions(source: string) -> { [number]: boolean }`

`functionDefinitions` marks the positions of `.` and `:` in function declaration names.

### `CallScanner.findCalls`

`findCalls(source: string, needle: string) -> { Call }`

`findCalls` finds calls matching `needle` outside strings and comments.

### `CallScanner.findReferences`

`findReferences(source: string, member: string) -> { number }`

`findReferences` lists the positions of `.member` outside strings and comments. It skips declarations and operands of type queries.

### `CallScanner.lineOf`

`lineOf(source: string, position: number) -> number`

`lineOf` returns the number of the line containing the given byte position.

## Lanes

A lane is a coding agent working on its own Git branch in a linked worktree. Anyone with read access
to the report files and processes can check their progress. To land a lane, take over its idle
worktree after review. Use the landing procedure in projects that authorize direct pushes to their
main branch. The project decides who may push, control peer processes, and release.

### `Lanes.classify`

`classify(lane: Observation, now: number, capSeconds: number) -> Status`

Pass one `Lanes.Observation` per lane. Supply its start time in seconds, whether its report file exists
(`reported`), and whether its process is still `alive`. Use the same clock for `startedAt` and `now`
and a positive time cap. This function only reads its arguments. It returns a `Lanes.Status` using
the first matching row.

| What you observe | Status |
| --- | --- |
| The report file exists | `reported` |
| The process has exited | `exited without a report` |
| Elapsed time has reached the cap | `over the cap` |
| The process is still within its time cap | `running` |

On hosts with `ps`, the supervision command reads the clock, checks the recorded PIDs and looks for
a report file in each worktree. Supply the cap in seconds, then five arguments for each lane.
Use a Unix timestamp for the start time and a report path unique to this run. An absolute report
path also works.

```sh
lute run tools/supervise-lanes.luau 3600 docs ../docs-lane "$started_at" report.txt "$pid"
```

The command prints the lane name, status and worktree on one line per lane. All four statuses are
normal output. Invalid arguments or a failed process inspection make the command exit with an error.

### `Lanes.selectStarts`

`selectStarts(pending: { Pending }, known: { [string]: boolean }, slots: number) -> { Pending }`

Give each `Lanes.Pending` entry a unique `name` and the path to its `brief` file. In `known`, set
a lane's name to `true` while its process is alive and to `false` after it exits. Every live lane
uses one slot, including lanes outside the queue. The function returns the first pending entries
that have never started, up to the number of free slots. It leaves both inputs alone. Duplicate
queue names, empty names or briefs, and negative or fractional slot limits raise an error.

### `Lanes.runTick`

`runTick(queue: Queue, runs: { Run }, host: QueueHost) -> ()`

To run one tick from a scheduler on a host with `ps`, give the command a slot limit, a cap in
seconds, a queue file, a state file and your project's launcher. Run it from the project root
with `execute_dir` set to the Execute checkout or installed package directory.
For example, this queue has two rows with a tab between each name and its brief path.

```sh
printf 'docs\tbriefs/docs.md\napi\tbriefs/api.md\n' > queue.tsv
lute run "$execute_dir/tools/tick-lanes.luau" 2 3600 queue.tsv runs.tsv ./start-lane
```

The command appends the name and brief path to the launcher's arguments. The launcher starts one
worker, redirects its streams, and prints its PID, a tab and its report path on one line. Give each
run its own report path, relative to the project root or absolute. A nonzero exit means the launch
failed and left no worker running.

Repeat the same command to print new reports, exits without a report and cap overruns, then fill
free slots. Each output line contains the name, status and report path. For a start, it contains
the name, `started` and the brief path. A live worker still occupies its slot after it reports or
reaches the cap. Use zero slots and omit the launcher to watch existing runs.

The command creates the state file as needed. It saves each launch before starting the next lane.
It remembers each status, so a late report prints once even after an exit. A run keeps its name in
the state file after it finishes. Use a new name for a new run. To include a worker already running,
add a tab-separated row while the scheduler is idle. The columns are name, Unix start time, PID,
absolute report path and last status (initially `running`). A dash in the PID column records an exit.
Use a separate state file for each queue and keep tabs and newlines out of names and paths.

Overlapping ticks use the same `.lock` directory beside the state file. If an interruption leaves
the lock, first confirm the tick has stopped. Its `starting` file names any launch in progress.
Check whether that worker started and add its row if missing, then remove the lock directory and
rerun the command. A launcher that returns an invalid result also leaves the lock for recovery.

In Luau, supply `pending`, `slots`, `capSeconds` and the launcher's argument array (`start`) in
`Lanes.Queue`. Pass the last saved list of `Lanes.Run` records, or an empty list on the first tick.
Each record holds `name`, `startedAt`, `pid`, `report` and `status`. An exited worker has a nil PID.
The caller runs one tick at a time against that list.

Inside a Git checkout the tick also runs [lane hygiene](#laneshygiene) under its lock before
starting workers. Set `EXECUTE_TRUNK` (default `main`) and `EXECUTE_LANES_ROOT` (default the
checkout path followed by `-worktrees`). Set `EXECUTE_EXTRA_MANAGED_ROOTS` to a colon-separated
list of directories owned by other checkout managers. The POSIX host uses Git with `merge-tree --write-tree`,
`realpath`, `lsof`, `ps` and `mktemp`. Standalone queues outside Git still supervise their workers.

| Function in `Lanes.QueueHost` | What the project supplies |
| --- | --- |
| `now()` | Return the current time in seconds. |
| `alive(pid)`, `reported(file)` | Check whether the recorded worker is alive and whether the report file exists. |
| `start(command)` | Start one lane with the supplied argument array and return its PID and unique report path. |
| `save(runs)` | Persist the whole list before returning. The tick saves observed changes and each successful start. |
| `notify(name, status, detail)` | Deliver a status line. An interruption between notification and saving can repeat it on retry. |

### `Lanes.hygiene`

`hygiene(config: Hygiene, host: HygieneHost) -> ()`

Pass the coordinating checkout (`repo`), local branch name (`trunk`) and managed directory
(`lanesRoot`) in `Lanes.Hygiene`. If a lane uses a fixed checkout for its branch, supply
`lanePath(branch)` returning its absolute path or nil for other branches. The tick resolves
symlinks on the configured path and Git's path so a temporarily detached lane still counts
as having a worktree. It checks the idle branch tip even while the checkout is detached.
List directories owned by other tools in `extraManagedRoots`, using absolute paths or paths
relative to `repo`. The tick leaves those
checkouts and their cleanup to their owner. A stale registration in one of these roots defers
Git's repository-wide worktree prune. On a live tick the pass fetches all remotes with pruning.
Set `dryRun = true` to preview cleanup using the current refs.
It checks each idle tip against the local trunk commit. A tip has landed if trunk contains it or
a conflict-free merge would reproduce trunk's exact tree, including after a squash landing.

Each `UNLANDED <lane> <commits> <age>` gives the local branch name (checkout path for a detached
HEAD), the number of commits outside trunk's history and the age of the tip in seconds. A
`DIRTY` line identifies pending worktree changes, which can give an idle lane a zero commit count.
The tick repeats findings until they clear. `REMOTE`, `NO_WORKTREE` and `STRAY` name nontrunk
remote branches, unattached local branches and linked checkouts outside the lanes root.

Only idle, clean, branch-bearing lane worktrees inside the resolved root qualify for removal.
The coordinating and primary checkouts, trunk, locks and parents of registered worktrees are
protected. The pass rechecks the checkout and worker before unforced removal, then deletes the
branch conditional on its inspected tip. A failed command prints `HYGIENE ERROR` with its reason.
Review any remaining branch on the next tick. Dry runs print `WOULD REMOVE` and skip mutations.

Supply `run(argv, cwd)`, `canonical(path)`, `busy(path, branch, refresh)`, `now()` and
`notify(line)` in `Lanes.HygieneHost`. Git output must preserve NULs, newlines and exit codes.
Resolve directory aliases, check worker ownership (including workers outside the queue), and
refresh the process census when requested. The packaged `tools/lib/lane-hygiene-host.luau`
adapter takes the config, a live lane-name predicate and an output function. It checks working
directories, open files and command lines, resolving `-C` and `--cd` paths against each process's
working directory. A temporary Git repository uses the built-in merge
rules to compare content independently of the adopter's custom merge drivers.
Custom schedulers can use the optional `QueueHost.hygiene(known)` callback or invoke the pass
directly while holding their tick lock.

### `Lanes.land`

`land(lane: Landing, host: Host) -> string`

In `Lanes.Landing`, supply the coordinating checkout (`repo`), the lane's `worktree` and `branch`,
the Git `remote` and the name of its `main` branch. Supply `setup` and `check` as argument arrays.
List the PIDs of peer lanes your coordinator owns in `otherPids`. An empty list works for a single lane.

The project supplies these functions in `Lanes.Host`.

| Function | What the project supplies |
| --- | --- |
| `run(command, cwd)` | Run the argument array in the given directory and return a `WorkerSetup.CommandResult`. |
| `releaseRunning()` | Return whether the project's release is in progress. |
| `waitForPoll()` | Wait until it is time to check again. |
| `pause(pid)` | Pause that peer and return a function that resumes the same process. Return `nil` if it has exited or was already paused. Check ownership and identity before signaling a process. Raise an error if the pause fails and leave the peer as you found it. |

To pause other work during the check, set `pausePatterns` to Luau patterns for peer command lines.
Supply `polling` in the host with these two functions from `Lanes.PeerPolling`.

| Function | What the project supplies |
| --- | --- |
| `processes()` | List the peers this coordinator owns and may pause, each with a `pid` and a `command` string. Exclude the coordinator, the check and its children. |
| `startCheck(command, cwd)` | Start the check once and return a function that waits up to the given number of seconds for its exit. Return `nil` on timeout or the command result on exit. If a host error ends the wait, finish or stop the check before raising it. |

The coordinator pauses matches before starting the check. Every three seconds while the check
runs, it asks for the list again and pauses matching newcomers. If a later scan or pause fails,
it waits for the check to finish, resumes the peers it paused and reports the error.

The coordinator waits for the current release to finish, then fetches the remote main branch and
rebases the lane onto it. On a rebase conflict it runs `git rebase --abort` and reports the error.
Setup runs in the lane. The coordinator pauses the peers for the check and calls every resume
function it acquired, even if another pause, the check, or a resume fails. A resume error identifies
the PID that needs attention.

Setup and checks must leave the same commit and a clean worktree. Once the check and resumes
succeed, the coordinator pushes that exact commit to the remote main branch with an ordinary
fast-forward push. If the push fails, the worktree and branch stay available. If main advanced,
run the landing procedure again to rebase and check the new commit.

After a successful push, the coordinator removes the worktree and deletes the lane branch only if
it still points to the checked commit. If you supply a `release` argument array, the coordinator
runs it from `repo` with the pushed commit ID appended. The release command must release that revision.
The call returns its full commit ID on success. A cleanup or release error includes the ID already
pushed so you can finish that step separately.

For an example in the source checkout, see `examples/lanes.luau`.

## Open Cloud

This module publishes a Roblox place version through Open Cloud and checks the key before it mutates
anything. It never logs, returns or stores the key; only the request function you supply receives it.

A `Policy` names the operator the key must belong to, the creator group that must own each destination,
the universes a key may publish to, and the contract names for structured errors. Map each universe to
`"private"` or `"public"`; a destination that reports `PUBLIC` visibility is admitted only where the policy
says `"public"`. `Deps` supplies the key, the HTTP request function, the clock in epoch seconds and the
pause between retries.

```luau
local version, destination, response = OpenCloud.publish(deps, policy, universeId, placeId, bytes)
```

Before uploading, `publish` introspects the key and reads the destination universe. If either check fails it
raises `{ contract = policy.contracts.refusal, reason, mutationIssued = false }` without sending the place.
It retries a rate-limited or server-failed upload twice, after 5 and 15 seconds. When no whole positive
version comes back, it raises a `policy.contracts.response` table with the last `status`, `attempts`,
`message`, the first 500 bytes of `body` and the checked destination as `openCloudPreflight`. Record that
failure as ambiguous: the upload may still have landed.

Asset tools can check an asset key before uploading or granting universe use. `assetScope` accepts an
introspection document and a requirement with the `operation` (`upload_asset` or `grant_asset_universe_use`),
the expected key owner, the required group, a lowercase hexadecimal nonce of at least 32 characters, the
frozen commit and an optional `nowEpoch`. It returns a receipt only when the key can create assets for that
group alone, with no user-owned fallback or wildcard resource. Otherwise it returns `nil` and a reason.

A product can verify each release from a value its servers write to a standard data store, such as a
[release verdict](#release-verdicts). `readEntry` reads one entry with a key that has data store read
access. It decodes an entry whose value is a JSON string. It returns `nil` and `missing`, `unauthorized`,
`http_<status>`, `malformed` or `request_failed` instead of a value when the read does not succeed.

In the Execute source checkout, see `extensions/roblox/open-cloud.verify.luau` for the executable specification.

This module exports the types `OpenCloud.Metadata`, `OpenCloud.Response`, `OpenCloud.Request`, `OpenCloud.Visibility`, `OpenCloud.CreatorType`, `OpenCloud.Policy`, `OpenCloud.Deps`, `OpenCloud.Destination`, `OpenCloud.PublishResponse`, and `OpenCloud.CredentialReceipt`.

## Rojo endpoint

Studio's Rojo plugin reconnects a place to the server it last used, and asks before the first sync. With several
Studios open, typing a port into the right panel is slow and easy to get wrong. This module writes the plugin's
saved endpoint for each place a Rojo project serves, so a Studio opened on that place syncs at once.

```luau
local pinned, reason = RojoEndpoint.pinFile(settingsPath, projectPath, io)
```

`settingsPath` is the plugin settings file Studio keeps for locally installed plugins, such as
`~/Documents/Roblox/<user id>/InstalledPlugins/0/settings.json` on macOS. `projectPath` is a Rojo project
with `name`, `servePort` and `servePlaceIds`. `io` supplies `read`, `write` and `now` in epoch seconds. Each listed
place gets that port, auto-reconnect is turned on, and the first-sync prompt is limited to places the project does
not list, unless the setting is already `Never`. Other settings and other places are kept. Pin before the Studio
opens. `pinFile` returns `false` and `project_unreadable`,
`project_invalid`, `project_name_missing`, `serve_port_missing`, `serve_place_ids_missing`,
`serve_place_id_invalid` or `settings_invalid` without writing. `project` validates a decoded project and `pin`
returns the updated settings without touching the filesystem.

In the Execute source checkout, see `extensions/roblox/rojo-endpoint.verify.luau` for the executable specification.

This module exports the types `RojoEndpoint.Project` and `RojoEndpoint.Io`.

### `OpenCloud.API_BASE`

This constant holds the Open Cloud origin that every request uses.

### `OpenCloud.PLACE_SCOPE`

This constant holds the name of the key scope that permits place publication.

### `OpenCloud.DECISION`

This constant holds the `decision` value recorded in every credential receipt.

### `OpenCloud.PROOF_SOURCE`

This constant holds the `proofSource` value recorded in every credential receipt.

### `OpenCloud.exactFields`

`exactFields(value: unknown, required: { [string]: boolean }, optional: { [string]: boolean }?) -> boolean`

`exactFields` returns `true` for a plain table that has every required field and no field outside the
required and optional sets.

### `OpenCloud.decode`

`decode(response: unknown) -> { [string]: unknown }?`

`decode` returns the JSON object from a successful response with a 2xx status, or `nil`.

### `OpenCloud.expirationMillis`

`expirationMillis(value: unknown) -> number?`

`expirationMillis` reads a UTC timestamp such as `2030-01-01T00:00:00.5Z` as epoch milliseconds.

### `OpenCloud.placeScope`

`placeScope(key: unknown, policy: Policy, universeId: string, now: number) -> boolean`

`placeScope` returns `true` when an enabled, unexpired key belongs to the policy operator and has exactly
one write-only place scope that includes the universe.

### `OpenCloud.destinationVisibility`

`destinationVisibility(universe: unknown, policy: Policy, universeId: string) -> string?`

`destinationVisibility` returns `PRIVATE` or an admitted `PUBLIC` for a group-owned (`groupId`) or user-owned (`userId` / `creatorType = "user"`) universe in the policy.

### `OpenCloud.preflight`

`preflight(deps: Deps, policy: Policy, universeId: string) -> (Destination?, string?)`

`preflight` returns the checked destination, or `nil` and `preflight_invalid`, `operator_preflight_failed`
or `destination_preflight_failed`.

### `OpenCloud.publish`

`publish(deps: Deps, policy: Policy, universeId: string, placeId: string, bytes: string) -> (string, Destination, PublishResponse)`

`publish` returns the new version as a string, the checked destination and the upload response.

### `OpenCloud.entryUrl`

`entryUrl(universeId: string, store: string, entry: string) -> string`

`entryUrl` returns the standard data store entry URL with each segment percent-encoded.

### `OpenCloud.readEntry`

`readEntry(apiKey: string, request: Request, universeId: string, store: string, entry: string) -> (unknown, string?)`

`readEntry` returns the entry's value, or `nil` and the reason the read failed.

### `OpenCloud.assetScope`

`assetScope(introspection: unknown, requirement: unknown, operators: { [number]: string }) -> (CredentialReceipt?, string)`

`assetScope` returns a receipt that names the operator from `operators`, or `nil` and the first reason.

### `OpenCloud.introspectAssetScope`

`introspectAssetScope(apiKey: string, request: Request, requirement: unknown, operators: { [number]: string }) -> (CredentialReceipt?, string)`

`introspectAssetScope` introspects the key with `request` and then applies `assetScope`.

## Register limit

In `Config`, supply a `label` for the report and the `roots` to search. Use Luau patterns in `include`
and `exclude` to select files by path. You also supply `compile(source)`, which must throw an error if compilation fails.

The module adds `UNOPTIMIZED` to the start of each source file so the compiler can't optimize away
registers the module needs. If a file fails to compile, `check` reports the error and keeps checking
the remaining files. It returns zero only if every file compiles.

```luau
local files = RegisterLimit.shipped(config, host)
local code = RegisterLimit.check(files, host.read, config, print)
```

In the Execute source checkout, see `extensions/luau/register-limit.verify.luau` for the executable specification.

This module exports the type `RegisterLimit.Config`.

### `RegisterLimit.UNOPTIMIZED`

This constant holds the text that disables compiler optimization when added to the start of a source file.

### `RegisterLimit.shipped`

`shipped(config: Config, host: SourceScan.Host) -> { string }`

`shipped` returns files under the roots in path order. Each path must match an `include` pattern and none
of the `exclude` patterns. The search skips missing roots.

### `RegisterLimit.check`

`check(files: { string }, read: (string) -> string, config: Config, report: (string) -> ()) -> number`

`check` calls `config.compile` for each file. For each failure it reports `<label>: FAIL <path>: <first line>`.
It also reports a summary and returns 1 if any file failed to compile.

## Scoped checks

Each `Group` has a `name`, Luau patterns in `paths` and `specs`, and commands in `checks`.
When a changed path matches a group, `select` includes that group and its commands. It includes matching
specifications from the group if they also pass the optional `keep` filter.

In the returned `Selection`, `groups` lists the matching groups in declaration order, `specs` lists the
selected specifications in sorted order, and `checks` contains the selected command arrays.
A command is selected once: groups that list the same argument array share one entry, and commands that
share only an executable stay distinct.

If nothing matches, the lists are empty. Selecting checks never runs a command or fails because a path
has no group. Call `unowned` separately to get those paths in their original order.

```luau
local selected = ScopedChecks.select(changedPaths, groups, candidateSpecs)
assert(#ScopedChecks.unowned(changedPaths, groups) == 0)
```

For the complete example, run `lute run examples/scoped-checks.luau` from the Execute source checkout.
The specification for this module is in `extensions/luau/scoped-checks.verify.luau` in that checkout.

This module exports the types `ScopedChecks.Group` and `ScopedChecks.Selection`.

### `ScopedChecks.matches`

`matches(path: string, patterns: { string }) -> boolean`

`matches` returns true if `path` matches any of the Luau patterns.

### `ScopedChecks.touched`

`touched(paths: { string }, groups: { Group }) -> { Group }`

`touched` returns the groups that match at least one changed path.

### `ScopedChecks.unowned`

`unowned(paths: { string }, groups: { Group }) -> { string }`

`unowned` returns the changed paths that don't match any of the supplied groups.

### `ScopedChecks.select`

`select(paths: { string }, groups: { Group }, candidateSpecs: { string }, keep: ((string, Group) -> boolean)?) -> Selection`

`select` returns the groups that match the changed paths, their matching specifications, and their distinct
commands. If you supply `keep`, it filters the specifications.

## Impacted groups

Use `impacted-groups` when a check group runs Luau specifications and you want to run it only when a change can reach them.
Each `Group` has a `name`, `entries` and optional `reads`. Entries are repository-relative files the group runs, such as
its specifications and the files that list them. `reads` holds Luau patterns for files the group reads at run time.

A `Source` supplies `read(path)`, which returns a file's text or nil, and `aliases`, which maps each require alias to
a repository-relative directory. Leave out aliases that point outside the repository.

### `ImpactedGroups.select`

`select(paths: { string }, groups: { Group }, source: Source) -> ({ string }, { [string]: string })`

`select` returns the names of the groups that a changed path can affect, in declaration order. The second result maps each
name to the changed path that selected it. A group is selected when a changed path matches one of its `reads`, is one of its
entries, or is reached from an entry through string requires in `.luau` and `.lua` files.

Requires starting with `./` or `../` resolve from the requiring file's directory, or from its parent for an `init` file.
`@self` and the supplied aliases resolve as Luau does, with alias names compared case-insensitively. A target resolves to
the first existing file among `.luau`, `.lua`, `/init.luau` and `/init.lua`. When none exists, all four count as reached,
so deleting a required file selects the group. Other requires are ignored. Each file is read at most once per call.

### `ImpactedGroups.requires`

`requires(text: string) -> { string }`

`requires` returns the string arguments of `require` calls in source order.

## Check reuse

Three small modules let a check runner skip work that already passed. Your code supplies `git(args)`, which returns
whether the command succeeded and its standard output, and a `Store` with `read(path)`, `write(path, text)` (creating
parent directories), `list(directory)` returning `{ name, directory, modified }` entries (empty when missing) and
`remove(path)` (recursive). Group, unit and tree names must be plain names, so a record path never leaves its root.

`config-source.new(read)` builds an [impacted groups](#impacted-groups) `Source` for a project whose `.config.luau`
lists require aliases. It reads each path at most once, remembers missing ones, and drops aliases that start with `~`.
`config-source.aliases(text)` parses the aliases alone.

`pass-records` reuses a whole group. `key(git, fresh)` is the tree id of a clean checkout, or nil when the checkout has
changes or `fresh` is set. Pass `records = { store, root, keepSeconds }`. `hit(records, key, group, runtime)` is true
only when the same group passed on the same tree with the same runtime string, and `record` stores a pass.
`prune(records, now)` removes tree records older than `keepSeconds` and leaves other directories under `root`.

`unit-reuse` reuses one unit of a group, such as one scenario, after the tree changed. `commit(git, fresh, runtime)` is
the head commit of a clean top-level checkout. `tree(source, kind, tracked, vendored?)` describes the checkout.
Its `kind`, from `kind(top, probe)`, reports `file` or `dir` for paths under the listed top-level names. `tracked`
comes from `tracked(git)`. `vendored = { prefix, pins }` makes a vendored file depend on the pin files, not its text.
`dependencies(entries, tree)` collects a unit's entries, their require closure, the repository files and directories
named in quoted literals, and the untracked generated files the closure reads. `plan(lookup)` takes `records` (with
`keep`), `group`, `runtime`, `commit`, `rows`, `tree`, `git` and `hash`. It returns, per row
`{ unit, entries, fixture? }`, the recorded commit to reuse in `skips`, the first changed dependency in `causes`, and
the `stamps` to record after a pass. A unit is reused when a record with the same runtime and generated-file hashes
(`hash(git, read, masks, inline)`) exists at a commit since which none of its dependencies changed. Rows that share a
`fixture` run together or not at all. After a pass, `record(records, group, unit, commit, stamp, now)` keeps the newest
`keep` records per unit within `keepSeconds`.

## Silent fallbacks

The check looks for three ways Luau code can silently substitute a value or ignore a result.

- `lookup-or-literal` flags a keyed lookup that falls back to a string literal.
- `discarded-pcall` flags a protected call whose result the code ignores.
- `display-empty-fallback` flags a display field that uses an empty string when a value is missing.

In `Config`, supply a report `label` and the names of the display fields in `displayFields`. Use `bestEffortWords`
to identify functions whose names mark them as best effort. Use `skipPaths` for patterns that match files
to skip and `teardownPaths` for patterns that match files where code may discard a protected call's result.

To allow a finding, give its `path`, `rule`, and `snippet` in an `Entry`. Set `disposition` to `authored`
or `pending` and give a `reason` of at least twenty characters. Your project supplies every entry and
every `Config` value.

The host supplies the `paths` to check and a `read` function. When `selected` is true, `check` considers
only entries under the specified `roots`. The check fails if an entry has an invalid reason or disposition,
if an entry matches nothing, or if a finding has no matching entry. The check prints pending entries.
A pending disposition on its own doesn't cause a failure.

```luau
local code = SilentFallbacks.check({
	config = config,
	roots = roots,
	selected = false,
	entries = entries,
	paths = SourceScan.collect(roots, host, "%.luau$"),
	read = host.read,
}, print)
```

In the Execute source checkout, see `extensions/luau/silent-fallbacks.verify.luau` for the executable specification.

This module exports the types `SilentFallbacks.Hit`, `SilentFallbacks.Entry`, `SilentFallbacks.Config`, `SilentFallbacks.File`, and `SilentFallbacks.Input`.

### `SilentFallbacks.normalize`

`normalize(text: string) -> string`

`normalize` collapses whitespace and limits the snippet to 160 bytes.

### `SilentFallbacks.lintFile`

`lintFile(path: string, contents: string, config: Config) -> { Hit }`

`lintFile` skips comment lines and returns findings for one file in line order.

### `SilentFallbacks.lint`

`lint(files: { File }, entries: { Entry }, config: Config) -> ({ Hit }, { Entry })`

The first list contains findings that no entry allows, sorted by path, line, and rule.
The second contains entries that didn't match any findings.

### `SilentFallbacks.unreasoned`

`unreasoned(entries: { Entry }) -> { Entry }`

`unreasoned` returns entries whose reason is too short or whose disposition is unknown.

### `SilentFallbacks.pending`

`pending(entries: { Entry }) -> { Entry }`

`pending` returns entries with the `pending` disposition.

### `SilentFallbacks.selectEntries`

`selectEntries(entries: { Entry }, roots: { string }, selected: boolean) -> { Entry }`

Pass `false` for `selected` to get every entry, or `true` to get only entries under the supplied roots.

### `SilentFallbacks.check`

`check(input: Input, report: (string) -> ()) -> number`

`check` validates the allowlist and scans the files. It reports failures and returns 1 if a check fails or 0 if all checks pass.

## Source scan

Your code supplies the roots and the allowlist. It also supplies a `Host` with `exists`, `kind`, and
`children` functions for inspecting paths. The scan handles the `kind` values `file` and `dir`
and skips paths of other kinds.

A root can be a file or a directory. For each root that exists, `collect` walks depth first, visits children
in name order, and includes files whose paths match the supplied Luau pattern. To compare findings with
the allowlist, give `reconcile` a function that produces a key for each finding and one that produces a
key for each entry. It reports findings and entries whose keys have no match.

```luau
local files = SourceScan.collect({ "src" }, host, "%.luau$")
```

In the Execute source checkout, see `extensions/luau/source-scan.verify.luau` for the executable specification.

This module exports the types `SourceScan.Host` and `SourceScan.Reconciled`.

### `SourceScan.normalize`

`normalize(text: string, limit: number) -> string`

`normalize` trims the text, replaces each remaining run of whitespace with one space, and limits the result to `limit` bytes.

### `SourceScan.inRoots`

`inRoots(path: string, roots: { string }) -> boolean`

`inRoots` returns true if `path` equals one of the roots or lies under it.

### `SourceScan.collect`

`collect(roots: { string }, host: Host, pattern: string) -> { string }`

`collect` returns the paths of files under `roots` that match `pattern`.

### `SourceScan.reconcile`

`reconcile<Hit, Entry>(hits: { Hit }, entries: { Entry }, hitKey: (Hit) -> string, entryKey: (Entry) -> string) -> Reconciled<Hit, Entry>`

`reconcile` returns the findings that no entry covers, in input order, and the entries that didn't match any findings.

## Worker setup

Each `StepOutcome` records the step's `name`, its `status` (`PASS`, `SKIP`, `WARN`, or `FAIL`), and
a `detail` explaining the result. The `Host` supplies the functions `run`, `exists`, `modified`, `read`,
`write`, `remove`, and `createDirectory`.

In `Config`, specify the `base` and `inputs`. The `directories`, `lfs`, `lock`, and `manifests` fields are
optional. Each `Input` lists its generated `outputs`, its tracked `sources`, and a `regenerate` command.
The outputs are up to date only if they all exist and none is older than a tracked source.

For a lock, supply the file's `path`, a `marker` where setup can record its hash, and the `sync` command.
After a successful sync, setup records the lock file's blob hash. Setup also removes undeclared generated
manifests that match the supplied pathspec.

If the command runner throws an error or returns a nonzero exit status, `commandStep` reports `FAIL`.
If a directory exists, `directoryStep` skips it. If creating it fails, the step reports `FAIL`.
When the worktree has changes or its status can't be read, `cleanTreeStep` reports `WARN`.
Only a successful status check can confirm that the worktree is clean.

The `ensureWorktree` function reuses a worktree only if it holds the specified branch. A different branch
or a failed Git operation results in `FAIL`. `prepareCheckout` returns a result for every step, starting with
the built-in steps and ending with any you added. Check `failureCount` before continuing.

To inspect the checkout without changing files, use `freshness`. Each finding has a `kind`, `subject`,
`detail`, and `remedy`. The `DIRTY_PATH_LIMIT` constant limits how many changed paths appear in a warning.
The `firstLine` function removes trailing whitespace from the first line of text.

```luau
local outcomes = WorkerSetup.prepareCheckout(config, host, {})
assert(WorkerSetup.failureCount(outcomes) == 0)
local findings = WorkerSetup.freshness(config, host)
```

In the Execute source checkout, see `extensions/luau/worker-setup.verify.luau` for the executable specification.

This module exports the types `WorkerSetup.StepStatus`, `WorkerSetup.StepOutcome`, `WorkerSetup.Step`, `WorkerSetup.CommandResult`, `WorkerSetup.Host`, `WorkerSetup.Input`, `WorkerSetup.Lock`, `WorkerSetup.Config`, `WorkerSetup.WorktreeSpec`, and `WorkerSetup.Finding`.

Use `Config` and `Input` to generate files locally. The API has no option to copy files from a reference checkout
and the host supplies no copy operation.

### `WorkerSetup.DIRTY_PATH_LIMIT`

This constant limits how many changed paths a warning lists. The warning gives a count for the rest.

### `WorkerSetup.firstLine`

`firstLine(text: string) -> string`

`firstLine` returns the first line of text with any trailing whitespace removed.

### `WorkerSetup.commandStep`

`commandStep(name: string, command: { string }, run: ({ string }) -> CommandResult) -> StepOutcome`

The supplied `run` function executes the command. If the process fails or `run` throws an error,
the step records the failure in its result.

### `WorkerSetup.directoryStep`

`directoryStep(path: string, exists: (string) -> boolean, create: (string) -> ()) -> StepOutcome`

The step uses the supplied functions to check whether the directory exists and create it if it's missing.
It skips an existing directory and reports any error during creation.

### `WorkerSetup.dirtyPaths`

`dirtyPaths(statusOutput: string) -> { string }`

`dirtyPaths` extracts the paths from Git's porcelain status output.

### `WorkerSetup.cleanTreeStep`

`cleanTreeStep(name: string, result: CommandResult, warning: (string) -> string) -> StepOutcome`

The step reports a clean checkout if Git confirms it. If the checkout has changes, it returns a warning
with the affected paths. If it can't read the status, it warns that the worktree's status is unknown.

### `WorkerSetup.failureCount`

`failureCount(outcomes: { StepOutcome }) -> number`

`failureCount` counts steps with status `FAIL`.

### `WorkerSetup.ensureWorktree`

`ensureWorktree(spec: WorktreeSpec, host: Host) -> StepOutcome`

`ensureWorktree` creates or reuses a worktree for the specified branch. It fails if the path holds another branch.

### `WorkerSetup.prepareCheckout`

`prepareCheckout(config: Config, host: Host, after: { Step }) -> { StepOutcome }`

`prepareCheckout` creates directories, downloads file contents for LFS pointers, syncs changed dependencies,
and regenerates missing or outdated inputs. After removing undeclared generated manifests, it runs the
steps in `after` and returns the results of all steps.

### `WorkerSetup.freshness`

`freshness(config: Config, host: Host) -> { Finding }`

`freshness` inspects the checkout without modifying files. It reports when the base has moved, dependencies
are out of sync with the lock file, LFS files still contain pointers, generated inputs are missing or out of
date, or generated manifests are undeclared.

### `WorkerSetup.describeFinding`

`describeFinding(finding: Finding) -> string`

`describeFinding` turns a finding into a message that names the subject, describes the problem, and explains how to fix it.

## Reviewed landings on a POSIX host

Use the packaged host modules under `tools/lib` from an authorized operator entry point.
Supply repository and worktree paths, branch conventions, commands, timeouts and a queue under an
ignored operations directory. `landing.command(policy, home, argv)` dispatches `enqueue <lane> [reason]`,
`hold <lane>`, `front <lane>`, a batch `[--] <lane> [reason] [<lane> reason]...` and a guarded trunk `push`. Set `report(repo, lane)` to return the lane's
report text; `enqueue` then refuses a lane whose report lacks the [summary block](helper-brief.md#report-summary), as
checked by `lane-reports.summaryProblem`. Set `git(argv, cwd)` to run a read-only Git command and return its standard
output. `enqueue` then refuses a lane whose worktree holds stray sed backup files, as listed by
`landing.strays(git, worktree)`. Each is a tracked or untracked path `<file>-e` beside a tracked `<file>`, which
BSD `sed -i -e` leaves behind. Set `markers(repo)` to return `{ claimed, landing }`, the directory of claim markers
and a landing directory. A queued lane's `<claimed>/<lane>.txt` then moves to `landing`, so its claim stops holding a
slot while it waits. A failed landing that pushed nothing moves it back for the fix. `lane-markers.move(from, to, lane)`
does one move and returns false when there is no marker or the destination already holds one.
Use `land-queue.inspect(dir, identity)` to read numbered queue entries in sequence order, the running batch leader's verified liveness (`alive`), and the latest failure detail per lane (`failed`). The result's `entries` carry `id`, `lane`, `sequence` and `running`. For one lane, `land-queue.laneState(dir, lane)` returns `waiting`, `running` and whether its history contains a successful landing (`landed`).

`land-queue.enqueue(dir, lane, reason)` returns the durable entry name. Enqueueing a waiting lane again replaces
its release reason in place and keeps its queue position and priority. Omit the reason to clear it.
Enqueue refuses a lane whose batch has started. Call
`land-queue.drain(dir, repo, land, log)` from the tick. A process-identity lock serializes consumers.

Each drain hands the queued entries to one batch landing, at most `maxBatch` of them when the operations policy sets it (the eighth argument of `land-queue.drain`); the rest wait for the next batch.
A waiting entry whose current release reason matches `release-outcome.namesFix` lands alone before held, fronted or ordinary work.
Updating the reason while the entry waits changes its eligibility. Multiple fixes take separate batches in queue priority order.
Ordinary waiting entries go in enqueue order. Pass an optional ninth `born(lane)` argument returning when the lane's branch was
created, or nil, to take the oldest branches first. A lane that failed and enqueued again, or waited behind slow
batches, then does not fall to the back while its branch ages. Unknown ages go last, and enqueue order breaks ties.
`land-queue.front(dir, lane)` moves a queued lane ahead of ordinary waiting entries, and `land-queue.hold(dir, lane)`
lands it alone: the next batch holds only that lane, and every other entry, including later ones, waits until it is
decided. Both return the entry name, fail for a lane that is not queued, and are cleared with the entry. `land hold <lane>`
and `land front <lane>` call them and print `HOLD <entry>` or `FRONT <entry>`. `land-queue.waiting(dir)` counts the
entries not yet in a batch, and `land-queue.withdraw(dir, lane)` removes a waiting lane's entry and returns its release
reason, refusing one that is landing now. `landing.run(policy, home, entries)` fetches
the trunk, rebases each lane in queue order onto the combined tip and fails only an entry whose rebase
conflicts beyond the configured rules. If the combined check fails, the batch logs a short failure summary before
attribution. Optional `policy.suspects(problem, lanes)` receives the full error and each candidate's
`{ name, paths }` diff and returns the matching lane names. When it finds none, `policy.groups` maps the failing
groups to the lanes whose brief or changed paths select them. Suspects are checked alone first, then the other lanes
are checked and landed as one group.
When no lane, or every lane, is attributed, the batch is split in halves until the failing lanes are isolated; the rest
still land. Each verified prefix is pushed as soon as its check passes, so a failure later in the search never delays
or undoes an earlier push. Each push whose lanes carry reasons is followed by one release with the distinct reasons joined by `; `.
Once a push succeeds its lanes have landed, even when its release then fails: each lane's `LANDED`
line names the tip it landed at and ends with a one-line `release held: <problem>` note, which the `results` ledger keeps.
The queue records the first enqueue time through reason updates and interrupted retries.
`status` shows the last five measured times to landing, newest first. It says “fix landing first” if the latest exceeds an hour.
Hosts can inject a seconds clock as the fourth argument to `enqueue` and the eleventh to `drain`.

To screen lanes first, set `policy.precheck.pool` to the shared headless slot pool and supply
`precheck.commands(config, name, paths, base)`. Each lane rebases independently onto the same fetched trunk commit, `base`.
The callback receives changed paths, including deletions, and returns ordered argument arrays to run in the lane worktree.
`land enqueue` calls it against the reviewed clean tip and its merge base with the local remote-tracking trunk.
This takes no batch lock and makes no fetch or rebase. Keep these commands cheap, such as a design round trip and
analysis of changed files. A failed screen writes the same detailed failure log as a batch and leaves the claim in place.
The authoritative batch repeats the screen after fetching and rebasing. Both stages validate report shape and
invoke the consumer's `report(repo, lane)` callback for any evidence checks.
Include any preparation those checks require. Each lane holds one priority slot through its rebase and commands.
Use serial commands that can finish inside that slot. The first failing command returns that lane for review.
Survivors keep their queue order and run the combined setup, checks and groups.

### Sharing checks across worktrees

Use [check-runner](../tools/lib/check-runner.luau) for checks at each stage.
Create a cache with `Runner.host(absoluteDirectory, runtime, capture, fresh?)` in each process.
Use one trusted directory outside the worktrees, the same runtime identity and the same name for equivalent checks.
The capture function takes a command and process options. A custom cache can supply
`{ records, runtime, git = function(cwd) return git end }` using [pass records](../extensions/luau/pass-records.luau).
`Runner.check(options, cache, cwd, name)` returns the result and a reuse flag.
Only a clean Git tree can hit. The runner checks the tree again before recording a pass.
Fresh runs bypass both reads and writes. Include all inputs outside the tree in the check identity.
For example, a baseline comparison needs its base revision.

```luau
local Runner = require("@execute/tools/lib/check-runner")
local Load = require("@execute/tools/lib/host-load")
local cache = Runner.host(directory, runtime, process.run)
local result, reused = Runner.check({
    label = name,
    log = print,
    load = Load.probe(process.run),
    run = function()
        return process.run(command, { cwd = tree, timeout = 900 })
    end,
}, cache, tree, name)
assert(result.exitcode == 0, Runner.detail(result))
```

Validate required completion receipts inside `run` before returning a zero exit code.
For a helper running several checks, `Runner.plan(cache, cwd, names)` gives `hits`, `pending` and
`passed(completedNames)` to record only proven successes.
Set `landing.policy.cache` to the same store. Group names are check identities.
The batch logs reused and run counts and passes only misses to the group command builder.
Set `checkName` for a reusable main check and `precheck.identity(argv)` for reusable pure prechecks.
Return nil for preparation commands. Setup, report and evidence checks always run.
For a single release check, pass `cache` and `name` to `checkout-check.start`.
For a parallel suite, use the runner per shard inside the suite. Never cache or retry a publication command.

`Runner.run(options)` runs without caching. The standard landing host logs load at start and failure.
Custom landing and release hosts supply `load` as above. The release worker accepts
`diagnostics(log)` for the complete failing output when the last line alone cannot establish the cause.
Under high failure load the runner retries one timeout or typechecker limit once.
A failed case, mixed diagnostic or unknown load prevents a retry.
Parallel hosts supply `alone(work)` to drain sibling checks before the retry.
Parallel lane prechecks reserve all slots for that attempt. For a combined command, the batch retries
identified groups separately only when other groups have recorded passes.

### Landing decisions

A landed lane's worktree and branch are removed as soon as its push and release step finish. A failed lane is reset to its
reviewed commit as soon as it fails.
`land-batch(base, entries, steps)` is the pure planning core for custom drivers. Its `steps.publish` runs once per verified prefix and raises
when that prefix did not land, failing only its lanes and returns the note when the push landed but the release held; the outcome carries it as `held`.
The outcome's `tips` and `notes` carry each landed lane's tip and note. Optional `steps.suspects(problem, lanes)` returns the lanes a failed
check is attributed to, `steps.decided(decision)` receives `{ name, tip?, note?, failure? }` the moment each lane is decided,
and `steps.progress(line)` receives each attribution or split decision.

`landing.command` writes its progress as it happens: one line per rebase, setup, check and group command with the lanes
it covers, then `passed` or `failed` with the failing shards and cases, each prefixed with a UTC time. A failed group
command is followed by one `failed shard <name>: <reason>; cases <case> | ...` line for each `Shard <name> failed:`
line in its complete output, naming in full up to four `✗` cases printed before that line. Each lane's
`LANDED` or `FAIL` line is written the moment that lane is decided, not when the batch ends. The lines go to standard
output, which the standard host sends to the batch log; set `policy.progress(line)` to send them elsewhere.
`landing.run` accepts an optional sixth `decided(decision)` argument with the same contract.

The standard host starts the batch detached and returns to helper dispatch. Each later tick records, in the
`results` ledger, every `LANDED` or `FAIL` line the running batch has already written to its log, and compares its PID
and start identity to record the rest once it ends. A lane whose rebase conflicted is restacked after the batch ends.
Entries enqueued during a landing form the next batch. A launcher may instead return the landing output as a string.
Supply an optional fifth `identity(pid)` argument to `drain` for a custom process host. Failed or
interrupted entries remain in the results ledger for review.
A failed lane's `FAIL` line names the failing shards and cases first, then `full output in <path>`: the whole check output is kept under `<queue>/failures/` and the line stays short (`land-failure`). `land-queue.held(dir)` identifies queued,
running and failed lanes for hygiene.
Supply an optional sixth `tip(lane)` argument returning the lane branch's commit, or nil, to recover
from a landing process that ended without recording a result, for example after a host restart. The
drain records each entry's tip when it first sees the entry. If the process is gone, the entry has no
release reason, and its branch still points at the recorded tip, the entry is requeued once in its
original position and logged as `REQUEUED`. A second interruption, a moved branch, or a release reason
records the interrupted failure for review. The tick passes `tip` when the host supplies
`revision(repo, ref)`; the standard host resolves it with `git rev-parse`.
A landing rebases each lane's branch, so a batch interrupted after its first rebase moves the branches it took. Supply
an optional tenth `clean(lane)` argument returning nil when the lane's worktree holds its branch with no changes, or a
problem otherwise. It replaces the tip test: such an entry is requeued once even though its branch moved, and an entry
whose worktree is dirty or mid-rebase records `interrupted landing and <problem>` for review. The tick passes `clean`,
reading the worktree under the lanes root with `git symbolic-ref HEAD` and `git status --porcelain`.

`land-host.new(policy, config)` implements the rebase and release hooks used by the landing driver.
When the release command fails, the optional `releaseHold(log)` policy function returns a one-line summary
of the release log, such as the held step and the failing checks, for the landing note.
Set `policy.detach = { state(config), resume(config) }` to release off the landing path. After the push, the batch
records each lane `LANDED` and retires it without waiting; a lane's note reads `release started: <log>`. The host
runs the release command detached with its own log, then re-enters your landing command with
`resume(config)` plus `release-done <token>`, which `landing.command` dispatches to `landing.settle`. The next batch
fetches, checks and pushes while the release runs; only a push from the primary checkout still waits for `releaseRunning`.
Releases coalesce. While one runs, a newer batch records its trunk tip and distinct reasons in `state/pending`
and its note reads `release pending: <tip>`. When the running release ends, `release-done` starts one more
release for the newest pushed tip, so at most one release is pending. A batch that finds the running release
dead settles it first. A failed or held release is written to `state/releases` as `HELD <tip> release held: ...`,
using `releaseHold(log)`, and never undoes a landing. Without `detach`, a release still runs inside the batch.
The detached release is not paused by the peer monitor. `state/releases` lists `STARTED`, `PENDING`, `RELEASED` and `HELD` lines.

Configure an optional backlog file for line union and an evidence directory. Evidence conflicts can be untracked only if Git
confirms that exact path is ignored. Execute removes the conflicting files from Git and the worktree.
Other evidence files remain available for review. Other conflicts abort the rebase and retain the lane.
The check callback can validate a complete result.

Batch landings may set `policy.groups = { rules, named, command }`. After the standard check, Execute
collects `named(repo, lane)` for every lane the candidate adds to the last verified tip: the fetched trunk, or the
tip this batch last pushed. Each rule is
`{ pattern = "^src/ui/", groups = { "layout", "input" } }`. Its Luau pattern matches repository-relative
paths changed between that verified tip and the candidate, including both sides of a rename. Lanes already pushed
were checked on their own tip, so a retry after a partial landing runs only the groups the remaining lanes select.
Execute runs `command(group)` as an argument vector in the candidate worktree once per selected group, in brief order
then rule order. A failure enters attribution, then the usual batch split. Each retry selects groups for its own tip.
A failed group is the one its `command(group)` ran. With merged `commands`, it is each selected group that
`groups.failed(detail)` names in the command's complete standard output and error, by default the `Shard <name> failed:` lines
(`land-failure`), or every selected group when none is named. The group step records these failed groups as the
command fails, and attribution maps only them to lanes. A failure outside the group commands is not attributed.
Set `groups.impacted(worktree, paths, from, tip)` to add the groups a change can affect, for example from
[impacted groups](#impacted-groups). Execute calls it with the candidate worktree, changed paths and their exact base and tip commit IDs, and adds its
names after the rule groups. Set `groups.commands(names)` to return the argument vectors for the whole selection, such as
one command that runs every selected group in parallel. Without it, Execute runs `command(group)` once per group.
Custom batch drivers receive the lanes the candidate adds as the second argument to `steps.check` and the verified
tip it builds on as the third.

Build `landing.Policy` from these five functions.

| Function | Return value |
| --- | --- |
| `config(home, lane, reason)` | A `Lanes.Landing`. For ordinary landings, set `release` to `{"git", "merge", "--ff-only"}` to advance the primary checkout. For a release reason, supply the publication command. Execute appends the reviewed commit. |
| `lock(repo)` | The shared landing and direct-push lock path. |
| `queue(repo)` | The queue directory, also used by the tick at `stateDir/land-queue`. |
| `commands(config)` | The result of `land-host.new` with the project's command timeouts, diagnostic summary, release-in-progress probe and release log path. |
| `peers(config)` | An inventory of the processes this coordinator owns. Add a `pool` when checks share machine-wide slots. |


`lane-peers.real(policy, worktrees)` inventories matching helpers and configured resource processes.
Supply process patterns for resources owned by the operation and helpers under the worktree root.
Set `workers` to command patterns, such as the check runner, to also pause any matching process whose working
directory is a lane worktree, whatever started it, for example a worker running inside another session. Workers are
paused with their child processes but do not mark a lane live in `helpers()`.
`withPaused` takes an owned inventory, catches newcomers during a check and resumes only acquired
processes on exit. A child release command wraps its check with `shipGuard` when `EXECUTE_CHECK_WINDOW`
is set so packaging, publishing and waiting can proceed with peers running.

## Dispatching capped lanes

Use `lane-operations.run(policy, action, repo, worktrees, host)` for a directory of queued briefs. Configure
the state directory, branch prefix, trunk, named resource, its slot limit and the cap bounds in seconds:
`caps = { minimum, maximum, open? }`. The first line of a brief reserves the resource with `yes` or `no`.
Set `lightSlots` to limit the lanes that do not reserve the resource; without it they are unlimited.
Finish reports before dispatching new work. `unreadSeconds` defaults to 900 and `unresolvedSeconds` to 14400.
Both clocks start at the report's modification time. `lanes read LANE` prints the current report and records its SHA-256
under `read/LANE`. Changing the report makes it unread again. A custom reader can use
`lane-reports.acknowledge(lane-reports.store(root), lane)`.
After the first limit, an unread report holds fresh dispatch. After the second, a read report also holds dispatch
until the lane enters the landing queue or continues. Archived reports and landed lanes do not count.
`status` lists blockers first and `admit` warns. Continuations and briefs with a `Production fix: <reason>`
or `blocks: ship` line can still proceed.

`landingFirst` defaults to true. The tick defers delegated launches while a batch or release runs and the
one-minute load average exceeds the logical core count. The standard host uses `uptime` and `getconf`.
Supply `load() -> { average, cores }?` on a custom host. Unknown load leaves dispatch open.
Set `releaseDir` to the repo-relative detached state directory (default `<stateDir>/release`).
A host can override the running marker check with `releaseRunning()`. The `releases` ledger also feeds
[blocking waits](quality-loop.md#velocity).
`startInterval` is the minimum number of seconds between delegated starts, including across ticks.
It defaults to 60 with landing priority and zero otherwise. Set zero for immediate starts.

Set `helperSlots(stateDirectory)` to return a nonnegative whole number for the combined limit in delegated mode.
Return nil to use the individual pools alone. The combined limit counts each active lane once, including native claims
and lanes that reserve multiple resources. Both pools share rank order. A continuation keeps its rank and effort
and gets the first offer of a slot ahead of a fresh brief of equal or lower priority.
Lowering the limit holds new starts and claims until there is room.
A full pool reports the queued brief and its slot holders. A queued brief protects its branch during hygiene. A finished lane with a report and a missing worktree prints a recovery diagnostic on each tick. Set optional `reportedIdleSeconds` to end an identified helper after its ready report and that many seconds of unchanged cumulative CPU time. Custom hosts supply `cpuTime(pid)` and `signal` to enable this behavior.
Configure `memory = { minimumBytes, maximumSwap, units }` to require available bytes per resource unit and a maximum swap fraction. Supply host `memory()` returning `{ availableBytes, swapFraction }` or nil. Unknown readings defer resource starts. Optional `units(body)` reserves slots per brief (default one). Observed open processes already consume host memory, so only unopened reservations are charged against available bytes.
A host with individually assigned resources can set `resourceKeys(body)` to return distinct identifiers and supply `resourceInventory()` returning two maps, identifiers already open and identifiers reserved externally with their owners. Each identifier is assigned to one lane at a time, including multi-resource briefs and other starts in the same tick. Reusing open resources still requires one unit of memory headroom. A host memory sample may include a `hold` message to defer starts under operating-system pressure.
With `owners.nativeClaims = true` and a configured marker directory, `claim LANE` checks the queued brief under the scheduler lock and moves it into that directory when capacity permits. Set `maxWaitingLandings` to refuse a claim while the landing queue holds more waiting entries than that, naming the depth, so lanes are not claimed faster than landing absorbs them. The claim first creates the lane worktree on `branchPrefix .. LANE` from the trunk, through `worktreeCommand` when set, and refuses an existing path. When the policy names `setup`, the claim runs that command inside the new worktree after releasing the lock, so ticks and landings continue during a long setup. It prints `CLAIMED LANE` once setup succeeds; a failed setup keeps the claim and names the command to rerun in the worktree. Start the native worker after `CLAIMED`. A tick that finds the lock held still starts queued landings, then fails naming the lock; a rebase conflict found then is printed as `HELD` for a manual restack. Remove the marker on release. Both native and scheduled workers consume the same resource and headless pools.
A claim rewrites its marker, so the marker's modification time records when the lane was claimed. When the host supplies `bootTime()` and `modified(path)`, a tick resumes a claim made before the host last started. It does so only if the claim's worktree remains, it has no report, it is not in the landing queue, and no recorded run or helper in its worktree is live. The tick moves the marker back to the queue and records a continuation, which gets the brief's full cap and runs in place like `continue`. A claim made after the restart is left alone.
A queued brief whose worktree or report already exists never stops the tick. When the host supplies `ahead(repo, branch, trunk)` and the lane branch has commits that are not on the trunk, the brief continues in place with its full cap. Otherwise the tick prints `HELD` with the reason each tick, and `status` lists the brief as `held`.
A separate `cap: <N>m` or `cap: <N>h` line within the bounds, or `cap: none` when `open` is set, and
an assignment are required. The run ledger records each lane's cap in seconds. An optional `rank: <n>` line starts the brief
ahead of unranked briefs, lowest rank first; judges use it for their ranked findings. A required `model: heavy`, `model: medium` or `model: light` line runs the
lane on that [tier's](helper-brief.md#model-tier) model, and `admit` refuses a brief without one. A live worker holds its slot through its report or cap overrun until it exits.
A `preview` only inventories hygiene and `status` only lists lanes. The `tick` action drains reviewed
landings, checks identity and reports, reconciles hygiene and launches eligible briefs in order.

With `owners.nativeClaims` and `prompt = { skill, never, neverAddition?, headers? }` configured, `prompt LANE` prints the native helper's
prompt from the claimed brief alone. Its first line is `model: <the tier's model on the primary harness>`, followed by `, effort: <level>` when the brief or harness names one. The rest names
the skill, brief, worktree and branch, the assigned resource or headless, each brief line whose name is in `headers`,
`never` followed by the host's optional `neverAddition`, the report path and the report summary.

Use `mode` or `lane-operations.dispatchMode(stateDirectory, default)` to read the persistent dispatch setting.
A queue with no recorded setting uses `policy.defaultMode`, a committed `solo`, `hands` or `delegated`. Without one it defaults to `delegated`.
With direct claims configured, `mode solo` keeps tick maintenance and landing active while
reserving eligible work for the operator. Claim independent briefs, start bounded background
operations, and return to each result before releasing its claim. Existing workers retain
their assignments. `mode hands` behaves like `mode solo` for the queue: the operator claims every brief and
dispatches [hands](quality-loop.md#hands-mode) for mechanical tasks, so the tick still starts no helper. `mode delegated`
resumes automatic starts. Every switch uses the tick lock.

Declare the primary as a native harness: `{ engine, models = { heavy, medium, light }, native = true }`. It is the
orchestrator's own workers, always available, and the tick never launches it. Optionally declare a
secondary command-line harness with its executable, heavy, medium and light models, argument builder, report
destination and exhaustion detector. The tick launches lanes only on the secondary, while its executable is
available and its quota permits. A confirmed exhaustion on exit records the reset time in
`<stateDir>/<secondary>-exhausted-until`; delete it to retry sooner. New starts are held until the reset,
then the unfinished lane resumes in the same worktree on the secondary, preserving the original deadline and
reserving capacity before continuing. A completed report, unrelated failure or expired cap never triggers
a continuation.

Give `secondaries = { first, second, ... }` instead of `secondary` to keep several command-line harnesses in order.
The tick launches on the first one that is installed and not exhausted, so a lane falls through to the next harness
when the first runs out of quota. Each harness keeps its own `<stateDir>/<engine>-exhausted-until` marker and recovers
on its own. A lane that exhausted one harness resumes on the next available one in the same worktree. Give either
field, not both; `secondary` alone behaves as a one-item list. Engine names must differ from each other and from the
primary. `lane-quota` builds a terminal diagnostic detector from configured patterns and a retry
interval. It accepts relative delays, epoch resets and local clock hints.

While no secondary is configured, installed or within quota, the tick starts nothing and prints
`WAITING for native <primary> (<reason>): <lane> (<model>), ...`. With several secondaries the reason lists each one,
separated by semicolons. The line lists each brief that would otherwise
start, with the primary model it asks for and `in place` for a continuation. `status` prints the same line
without the briefs. The orchestrator starts those lanes natively and moves their briefs out of the queue,
for example into the `owners` marker directory.

For a local command, construct the standard host with `lane-operations.host`. Supply `primary`,
`secondary`, `peers`, the executable resolver and the landing entry point as an argument vector.
The host launches each secondary worker in its own worktree, passes the brief on stdin, and monitors the report.
Give each harness a stable `engine` name for the ledger. Set `command` when the secondary's executable differs from that
name, for example an absolute path. Its argument builder receives the worktree, report path, model and the tier's effort, if any. Set `reportOnStdout` for a
harness that writes its final report to stdout. Other harnesses receive their report path as an argument.
Set `promptFlag` for a command line that takes its prompt as an argument rather than on stdin: the host appends
that flag and the brief's text after the harness's own arguments.
`legacyHarness` identifies the launcher used by existing seven-column run ledgers.
Map `heavy`, `medium` and `light` to the harness's current large, mid and small models, in step with the other harnesses. Choose the tier and the reasoning effort by [work type](helper-brief.md#model-tier).
An older generation can cost another review round on difficult decisions and erase any savings.

Either harness may set `efforts = { heavy?, medium?, light? }`, a reasoning effort per tier. The secondary
receives it as the fourth argument, and the native helper prompt prints it after the model. A harness whose models
encode their thinking level in the id, such as Antigravity's Gemini models, needs none.

`cli-harnesses.codex(options)` and `cli-harnesses.claude(options)` return ready secondaries for the Codex and Claude Code
command lines. Both take `{ models, efforts?, command?, worktree?, retrySeconds? }`. Codex runs `exec` in the worktree,
passes a tier's effort as `model_reasoning_effort`, and saves the final chat message to `<lane>.last-message` beside
the helper's `<lane>.txt` report. If Codex exits with a missing or incomplete report, the tick and lane status
identify the problem and show both paths. The host preserves the files the helper produced. Claude Code runs
headless with `-p`, uses the engine name `claude-cli` so it can sit beside a native Claude primary, and writes its
final message to stdout as the report. `worktree(tree)` maps the ledger's worktree path to the directory the tool
should open, for example a physical path behind a symlink. Both detect usage limits, rate limits and HTTP 429 as
exhaustion and retry after `retrySeconds`, one hour by default, unless the message names an earlier reset.

`cli-harnesses.antigravity(options)` runs the Antigravity command line (`agy`) headless with the brief as its `--print`
prompt, the worktree added as a workspace directory and its final message on stdout as the report. It also takes
`engine`, so one host can list it twice with different model families, each with its own quota marker, for example
`antigravity-claude` and `antigravity-gemini`. It reads rate limits, quota and `RESOURCE_EXHAUSTED` errors as exhaustion.
Antigravity names a model's reasoning level in its id (`claude-opus-5-5-high`); with `effortInModel`, give each tier a
model stem (`claude-opus-5-5`) and the harness appends the lane's effort, `medium` when none is chosen, instead of passing `--effort`.

`antigravity-harness.harness({ script, command?, models?, extra? })` returns a secondary harness that runs each
lane as a conversation in the Antigravity desktop app. It uses [`tools/antigravity-helper.luau`](../tools/antigravity-helper.luau).
The defaults are Gemini 4 Neon at maximum thinking, Hydrogen at high thinking and Carbon. `extra(tree)` adds per-lane arguments such as
`--workspace` or `--timeout`. The helper refuses with exit 3 when the app is not running, and binds the worktree as
the conversation's workspace. It writes the final message to the report. It reports quota exhaustion in the form
the harness's detector reads. The [Antigravity adapter](../adapters/antigravity/README.md) has the full contract.

Set `grace` in seconds to keep hygiene away from a worktree that holds a live helper started outside the
tick or that was created within that many seconds.

Set `objectives` to a backlog path to allow perpetual briefs. A brief may add `objective: <anchor>` naming
an `<a name="...">` anchor in that file. The worker is told to leave its follow-up brief in
`<stateDir>/next/<lane>.txt`. Once the lane is in the landing queue, the tick moves the follow-up into
the queue under the next numbered name, so each objective keeps one lane running.

Set `owners` with extra worktree roots, an orphan age and an optional marker directory under the state
directory, and supply `resources` to the host. Each entry gives a resource process PID, its age and
the file path it holds open. A resource held by a live lane counts against the slot limit. One older than
the orphan age whose lane worktree is gone or idle is sent `TERM`, then `KILL` after ten seconds if it
keeps the same start identity. A `<markers>/<lane>.txt` file marks a lane started outside the tick as live.

The `close` action with a PID closes one resource process now. It refuses a process with no document in a lane
worktree unless the host supplies `withExternalClose(resource, close)`. The host verifies ownership,
holds the reservation while calling `close()`, and returns its result or a refusal reason.
A live worker or marker restricts closing to callers in the owning worktree or its subdirectories.
The host resolves both directories before comparing them. Pass the shared queue repository as `repo` from every worktree.
Pass the target and optional note returned by `lane-operations.action(argv)` after the host in `run`.
See [Velocity](quality-loop.md#velocity) for the operator's `continue` and `wait` commands.

Set `premise = { behind }` to require a `verified: <commit>` line naming the trunk commit a brief was checked
against. A queued brief without one, with a commit that is not on the trunk, or more than `behind` commits old is
`INVALID` and does not start. A marker brief is reported when its commit is missing or not on the trunk. The
`admit` action applies every brief rule to one file and fails with the reason, before a lane starts outside the tick.
Supply `stacked(repo, branch, trunk, prefix)` to make `admit` print a `WARN` when the lane's branch holds another lane's
commits that are not on the trunk. It returns those lanes' names. The standard host supplies it.
Set `checkBrief(body, repo)` to add the product's own brief rules, such as naming only check groups that exist. A returned
reason makes the brief `INVALID` and fails `admit`, so a bad brief is refused before it starts instead of at landing.

Set `restack = { note }` to restack a lane automatically. When a landing fails on a rebase conflict, the lane's
worktree is clean and it has not failed that way before, the tick runs `continue` for it with `note`. Write the note
to tell the worker to rebase its commits onto the trunk, resolve each conflict keeping both sides' intent, rerun its
brief's checks and write its report. The reviewer enqueues after reviewing the report. Otherwise the tick prints
`HELD <lane>` with the reason, and the operator restacks it. The tick passes the matching `restack(lane, reason)`
function as the seventh argument of `land-queue.drain`. The second argument carries the optional release
reason, which the tick asks the worker to include in its report.
When the host supplies `branchCreated(repo, branch)`, the tick passes it for each lane's branch as `born`, so landings
take the oldest lane branches first. `branch-age.created(run, refs, branch)` dates a branch the way `branch-age.read` does.

Set `relane = { landing, hold }`, two directories under the state directory, with native claims to enable
`relane LANE`. It refuses a lane with a live worker, uncommitted changes or a landing in progress. It records the lane
branch's commits ahead of the trunk and withdraws its waiting landing. It writes `queue/<next>.txt` from the claim or
landing marker's header block, with `verified:` moved to the trunk when the host supplies `revision`. The new brief
asks the worker to cherry-pick those commits in order, rerun checks and report the results with any release reason.
The reviewer enqueues after review. The command then deletes the worktree and branch unmerged and moves the
marker to `hold` with a `Relaned as <next>` note naming the commits. `lane-operations.relaneName(lane)` names the next
lane: `12-name` becomes `12r-name` and `12r-name` becomes `12rr-name`.

Set either limit of `stall = { waiting?, resource? }` in seconds. Each tick prints `STALLED` for a brief that has waited that long since
it was last written, and for a resource process that old with no open document. Supply `resources` for the second.

## Channel promotion

A release can move one reviewed commit through ordered channels, for example development, staging and
production, from an authorized operator entry point. `promotion.sequence(spec)` runs each channel's stage
in order. Before every stage it confirms that the checkout's head and the remote both still name the source
and that the checkout is clean. Set the optional `contains(ancestor, descendant)`, for example backed by
`git merge-base --is-ancestor`, to let the sequence continue when other work landed on the remote after the source:
the remote then passes while it still contains the source. `onRemote(source, remote, contains)` is that rule, and
`pinnedRemote(source, remote, contains)` wraps a remote reader so a stage that compares the remote with the source
sees the source while the remote contains it. Before a stage it asks the optional `admit(channel)`, which
returns a reason to hold that channel, such as a missing smoke test, or `nil` to start it. After every stage it asks `published(channel)` to prove the publication
from the stage's own journal, so a stage that returned success without recording its publication still
stops the sequence. Each refusal is formatted by `held(channel, problem, detail)` and logged:
`clean_primary_source_required`, `sequence_source_changed` or `sequence_publication_unproven`.

Run each stage in a child process with `promotion.supervise(command, supervision)` when a stage can hang.
The child writes heartbeats to `beatPath` with `encodeBeat({ pid, at, phase, budget })`, naming the process
tree that owns the current phase and how long that phase may stay silent. The supervisor kills that tree
through `killTree` once the phase stays silent past its budget and returns the child's result with the
stall reason, so the caller can print where to resume. Creating `stopPath`, `SIGINT` or, when `terminate`
is set, `SIGTERM` calls `interrupted(code)` and exits with 143 or 130 while the child keeps running for
reconciliation.

The module also covers smaller parts of a promotion. `boundedRead` retries a file read that returns
nothing within `stallSeconds`. `parallel` runs commands together and keeps a runner that throws as exit
code 127. `pruneCheckouts(host, prefix, keep)` removes detached release checkouts named by commit under
`prefix`, except the one in use and the newest other one. `sourceEntries` splits `git cat-file --batch`
output, and `resolveLfs` replaces a Git LFS pointer with its local object after checking size and digest.

Keep one publication journal per target with `release-journal`. Write a pending record before the upload
and its terminal outcome after. `record(store, canonical, commit, status, bytes, observation, digest)`
writes the encoded outcome once under `<target>.<commit>.<status>.json` beside the target's current record
`<target>.json`, reads it back, and only then points the current record at it. It returns the immutable
path, or `nil` and the problem. A repeated observation of
a `HOLD`, `REFUSED` or `AMBIGUOUS` outcome that differs from the first is kept under its own digest, so
evidence is never overwritten. `write`, `writeOnce` and `writeOnceDocument` report
`receipt_write_failed`, `receipt_readback_failed` or `immutable_receipt_exists` instead of throwing.
`attemptPath` and `payloadPath` name the attempt files and the retained payload. When an upload's outcome
is ambiguous, keep the journal and read the destination back: `landedSince(attemptedAt, updateTime)` says
whether the destination changed at or after the pending record's time. If it did, hold the unknown
version for a person; if not, the upload never landed and may be retried.

Retain successful releases with [journal retention](#machine-wide-check-slots-and-journal-retention) and
read automated release checks with [release verdicts](#release-verdicts).

## Machine-wide check slots and journal retention

Point every checkout at one host directory and configure the same positive slot count.
`ops-slots.withRun(directory, priority, count, work)` passes a reservation function to the scheduler.
Reserve a worker name before starting the child, pass its ticket to `adopt` in the child, and `release`
the ticket after the worker exits. Priority remains advertised while the run waits and works.
Existing workers finish. Ordinary runs wait for priority calls to finish before taking another slot.
Waiting reservations take numbered tickets under `queue`. A free slot goes to the oldest waiting ticket whose range
contains it. A waiter whose range has no free slot does not hold up a later request that can take a different free slot.
A priority reservation yields only to earlier priority tickets. `reserve(name, slot)` waits for that one slot and takes no ticket.
`reserve(name, first, last)` takes any free slot from `first` to `last`, so a run can keep low slots free for
priority checks. Pass the configured count as `last` to set only a minimum slot, or leave `first` nil to start at slot 1.
A range reservation rescans its whole range on every retry inside the claim loop. Tickets of ended processes are skipped.
A peer pause can first drain the configured pool, pause owned workers, and release the slots to its priority check. Owner identity includes process start time for stale-slot recovery. Hosts can supply a PID identity provider.

Call `ops-retention.run(root, policy, dryRun, completed)` under the release writer's lock. Supply the
per-channel history path, number of successes to retain, known journal directories and filename classifier.
Each target identifies its current releases, supplies the version of each successful publication, validates a terminal proof and recognizes each resolved
sibling. Pin active source IDs and evidence paths across channels. Unrecognized, unfinished and ambiguous
groups are held. Removal requires enough successful versions to establish a cutoff and removes each
publication proof last for interruption recovery. A dry run returns the same file and byte counts without
writing history or removing files. Pass a completed ID only after promotion succeeds.

## Release verdicts

A product can verify each release automatically: the first server or process of a new version runs a bounded
self-test and records a verdict. `release-verdict(release, verdict, required)` returns `nil` only for a
finished, passing verdict bound to the released target, version and commit that includes every required
check. Otherwise it returns a reason, and that target still needs the manual check where users run it.

## Release outcomes

A release is proven by what its users meet, so record one live probe result per release with `release-outcome`.
The product supplies the probe, such as the seconds until a user can act, and stores the bytes beside its release
journals. `record(bytes, release, { result, value })` returns the next bytes. The result is `unproven` when the
release is published, then `pass` or `slow` with its measured value, or `refused`. A later probe replaces the
release's result; `unproven` never does. `classify(value, slowAfter)` chooses between `pass` and `slow`.

Before a release, `refusal(bytes, limit, reason)` returns `release_outcome_unproven:<count>` once that many
releases in a row are unproven, or `release_outcome_refused:<release>` while no later release has been proven.
Return it from `admit`, for example for the last channel. A missing limit never refuses. Neither does a reason
with `fix: <what>`, even when the record is damaged, so a broken release can always be repaired.

## Operator brief

The optional `tools/lib/lane-reports.luau` module lists every unacknowledged report in sorted order with
`unread(store)`. Supply lane names, report and marker readers, a marker writer and a content digest.
`acknowledge(store, lane)` records the digest and returns the exact report to display. Revised reports
appear again. Without the tool, list the nonempty reports, compare each digest with the saved digest
for that lane, and record the digest of the version you reviewed in the lane state directory.

An operator that reads procedures and a handoff note follows them poorly and trusts stale lines. `operator-brief`
derives the next move from live state instead, so the product's one command replaces both.

`compose(sources, idle, limit)` returns the text. Each source has a name and a `read` function that returns items
`{ text, move?, broken? }`. `Next` is the first broken item's move in source order, then the first other move, then
`idle`. Order sources by urgency. `Broken` lists every broken item before the sections, and each section shows at
most `limit` items. An item with `kind` and `lane` collapses with the others of its kind and broken state into one line
naming their lanes, so a long run of alike rows costs one line. A source that fails becomes a broken item, so a missing fact never reads as a healthy one.

`branches(lanes, host)` finds lane branches ahead of the trunk, the branch each one is stacked on, whether that
parent has `moved`, and how many of its commits already `landed` under another id. `lanes(lanes, host, branches)`
lists working, quiet, capped, reported and unowned lanes. A lane has reported when its report is newer than its work, and is quiet when its worktree, commits and optional
`evidence` path have not changed for `quietAfter` seconds. `landings(lanes, host, branches)` lists pending and running
landings, a running one whose process is gone, and the latest failure of each remaining branch.
It lists a lane stacked on another lane's branch, even when that parent has not moved, with the restack move.

The product configures the state directory, marker directory, branch prefix, trunk and the text of each move, where
`{lane}` and `{worker}` are replaced; a brief names its worker with a `helper: <name>` line. The host supplies `run`, `now`, `modified`, `created` and `identity`. The module only reads.

## Branch age

A short branch lifetime keeps lanes small and stops abandoned work from drifting. `tools/lib/branch-age.luau` reads
branch and checkout ages through an injected `run(argv)` that returns Git's standard output, or an empty string on
failure. `read(run, { trunk, remote })` dates each local branch except the trunk by its oldest reflog entry, falling
back to its oldest commit ahead of `<remote>/<trunk>` and then its tip, and each remote branch by its oldest commit
ahead. `created(run, refs, name)` dates one local branch the same way, or returns nil. `checkouts(run, refs)` lists detached worktrees, such as release checkouts, with how far their head is behind
the remote trunk in seconds.

Pass `limits = { limit, warn? }` in seconds. `items(entries, now, limits)` returns
[operator brief](#operator-brief) items: a branch past `limit` is broken with kind `stale branch`, one past `warn` has
kind `aging branch`, and a younger one is listed plainly. `checkoutItems(checkouts, limits)` breaks a checkout `limit`
or more behind the trunk with kind `stale checkout`, so long-lived checkouts may outlive the branch limit but not
fall behind by it. `stale(entries, now, limits)` returns the names past `limit`, for example to refuse new lanes.

## Operator process

The [six-point process](quality-loop.md#process) depends on a few facts an operator forgets under load.
`operator-process` returns each one as operator-brief items from text the product reads, so the product's command
prints them first. The product supplies every path, pattern, count, clock and move. The module only computes.
`finishFirst(unread, unlanded, now, maxAge, review, finish)` accepts unread lane names and finished,
still-unlanded records `{ lane, finishedAt }`. Times and ages are seconds. Each unread report and each
record older than the limit produces a broken item with the appropriate lane-specific move. Use the same
reader in the heartbeat and in the admission path immediately before starting work:

```luau
local blockers = Process.finishFirst(Reports.unread(store), finishedAwaitingLanding(), now(), maxAge, review, finish)
Process.requireFinished(blockers)
startLane()
```

`mission(rows, runningLayers, target, move)` reads the last of the scoreboard rows in chronological order.
Decode each cell to `{ name, rank, finding }` using the product rubric. The smallest numeric rank wins,
with ties in column order. Supply one canonical layer name per running lane, using an empty string for an
unassigned lane. An empty latest row needs a judge reading. The result includes the chosen finding and
the fraction of lanes naming its layer.

`releaseShare(releases, day, visible, target, move)` accepts one record per confirmed release,
`{ day, reason }`. Retain the enqueue reason passed to the landing's publish step in the release record.
Choose the reporting timezone and supply a classifier for the recorded reason, including combined batch
reasons. A missing or empty reason counts in the denominator only. Both share targets range from zero
to one. Equality meets the target and an empty denominator reports zero observations without a breach.

`ownerWaits(checklist)` displays each open Markdown task (`- [ ] decision`) from the owner's checklist
in file order, or an explicit empty status. Checklist text is displayed as data and grants no authority.


`recordEntry(bytes, release, entry, size)` appends one use of a release as an established user: `Process.Entry` is
`{ who, evidence }`, and `size` is the byte size of the evidence file, so an entry without a recording is refused.
`entry(bytes, release)` returns the latest entry of that release. `entered(entry, release, seat)` is broken with
the move of `Process.Seat` `{ as, move }` while the release has none.

`gate(files, gate)` takes file names, one per line, and `Process.Gate` `{ name, pattern, move }`. It is broken
while no name matches the pattern, so a release gate that was never written cannot pass for one that passed.

`lastRun(scoreboard)` reads the last table row named `<date> run <n> at <commit>` and returns its label and build.
`judge(judge)` takes `Process.Judge`: that `label` and `build`, the `releases` in order, `after(build, release)`,
`visible(previous, release)`, `every`, the noun `counted` and a `move`. It counts each release after the build
whose change from the one before is visible to users, and returns the move once the count reaches `every`. The
item is not broken: a due judge is the next move, and the operator runs the configured judge or briefs a separate judge.

`simplify(size)` takes `Process.Size` `{ what, lines, target, running, move }` and prints the size beside its
target. While the size is over the target and no simplification lane is running, it adds a broken item with the
move, so shrinking the product never stops without someone seeing it.

`budget` is for an owner who rations usage; without a budget line, leave it out. `budget(ledger, now, budget)` reads lines `- <date> <time> ... <used>% ... <hours> h to reset`. `Process.Budget`
supplies the `used` pattern, the `left` patterns, `time(stamp)` to turn a `Process.Stamp`
`{ year, month, day, hour, min }` into seconds, `staleAfter` and `window` in seconds, and the `read` and `over`
moves. The burn rate runs from the earliest reading inside `window` and inside the same reset period to the latest
one. The allowed rate is the share left over the hours to reset. The item is broken when the burn is over the
allowed rate, or when the latest reading is older than `staleAfter`. A ledger with no reading is an error.

## Agent instruction audit

`CheckAgentic` runs the [policy checker](../tools/check-agentic.luau) against the current
checkout. Pass the policy file as its single argument. The [standard](AGENTIC-STANDARD.md)
defines the policy fields, diagnostics and review criteria.

## Stall evidence

The optional `tools/lib/stall-state.luau` module formats macOS process evidence.
Call `records(pid, run)` with a process runner that returns standard output on success and nil on failure.
Each returned record has a filename suffix and bytes for the caller to retain. The state record includes
the descriptor count and the identifiers of pipes and FIFOs. See the [manual procedure](OPERATING.md#stall-check).

### Place publication evidence

Use the place evidence module when binding a publication receipt to a version and destination.
Supply your own authenticated place reader and expected root flag.

```luau
local Place = require("@execute/extensions/roblox/place-evidence")
local version = assert(Place.version(receipt.placeVersionId))
assert(Place.matchesResponse(receipt.publishResponse, version))
local observed, reason = Place.readback(readPlace, key, universeId, placeId, expectedRoot)
assert(observed, reason)
```

### Join a background checkout check

A release worker can reuse a finished check bound to the same source, tree and worktree. Supply the reader, process liveness probe, wait function, checkout fingerprint and expected success line. Failures retain their diagnostics even when the checkout later changes.

```luau
local Check = require("@execute/tools/lib/checkout-check")
local record = Check.join(reader, resultPath, candidate)
if record and Check.failed(record, reader.passLine) then
	print(record.log)
end
```

### Issue one journaled place publication

After recording write-ahead intent, call the single-attempt operation with an authenticated reader, sender and destination policy. It checks the destination before calling the sender and records the response and final readback. Persist the returned fields even after an uncertain response or a lost final read. The caller owns authorization, retry decisions and the journal.

```luau
local Publication = require("@execute/extensions/roblox/place-publication")
local status, reason, fields, version = Publication.run(request, host)
recordDisposition(status, reason, fields, version)
```

Start a background check with `Check.start(worker)`. Supply a candidate reader, checkout fingerprint, scheduler, check command and record writer. The worker waits for a ready candidate and an idle host. Its handle exposes `failure()` for the log of a failed check and `settle()` to finish ownership of the worker.

### Read files from a Git revision

Publishers can share one reader across manifest, build and evidence checks. A batch warms the same cache that individual reads use, including missing blobs. Branch and tag names are read afresh. The host owns command execution, timeouts and LFS object access.

```luau
local Files = require("@execute/tools/lib/revision-files")
local files = Files.new({
	read = gitShow, -- accepts one revision:path and returns bytes or nil
	batch = catFileBatch, -- accepts ordered keys and returns git cat-file --batch output
	resolve = function(bytes) return bytes end,
})
files.prefetch(commit, paths)
local manifest = files.read(commit, "manifest.json")
```

### Read retained place receipts

Use the receipt decoder before resuming a publication. It checks the destination, disposition and the evidence fields required at that stage. Supply a validator for the source, artifact and operator bindings in your receipt format. The validator can allow additional fields for a specific disposition.

```luau
local Receipt = require("@execute/extensions/roblox/place-receipt")
local row, problem = Receipt.decode(savedBytes, {
	name = "publish.v1", target = "lobby", universeId = "1", placeId = "2",
	validate = function(value, allowed)
		allowed.operator = true
		return value.commit == expectedCommit and value.attempt == artifactDigest and value.operator == expectedOperator
	end,
})
```

A missing receipt returns two nil values. Malformed evidence returns `receipt_invalid`. Publication fields are checked for presence. Call the content validators for version and destination readbacks before accepting a completed publication.

### Read a release journal across retained checkouts

```luau
local journal = Journal.rooted({ activeRoot, archiveRoot }, host)
local paths = journal.list("receipts")
local retained = journal.read("receipts/target.json")
journal.ensureDirectory("receipts")
journal.create("receipts/attempt.json", bytes)
```

Supply filesystem operations through `readFile`, `listDirectory`, `createReceipt` and `ensureDirectory`. Use exclusive creation in the host. Reads check each root for disagreeing bytes even when another process adds a copy after listing. Listings retain first-seen order and collapse duplicate names. Creates and directory operations use the first root.

### Bind prepared place inputs

```luau
local paths = { buildOutput = outputPath, projectFile = projectPath, identityFile = identityPath }
local attempt = PlaceEvidence.prepared(paths, preparedBytes, sha256)
assert(PlaceEvidence.matchesPrepared(attempt, paths, isSha256))
```

Supply `artifact`, `projectBytes` and `identityBytes` from the prepared checkout. The journal can retain the returned paths, digests and artifact size. The reader validates the stored shape and destination paths. Comparing the recorded digests to fresh bytes remains the caller's responsibility.

Configure `extensions/luau/attribute-access` with the permitted string length,
bounded functions, protected receiver names and attribute keys, and excluded
paths. Use `lintFile` for editor findings or `lint(files, exemptions, read)`
to resolve constants across a selection and report stale exemptions.

`SilentFallbacks.checkRoots(selection, policy, host, read, report)` runs the
silent-fallback check on selected roots. An empty selection checks the full
configured roots and their exemptions. `AttributeAccess.configure(policy)`
returns file, corpus and reporting entry points for the same source host.

## Row merge driver

`tools/merge-rows.luau` is a Git merge driver for Markdown tables whose rows are keyed by the first cell,
such as the checklist tables that `checklist-burndown` counts. Without it, Git conflicts whenever two branches
change neighbouring rows. With it, each side's edit to a different row merges, and the table keeps one row per key.
The acceptance ledger is such a table: mark `ACCEPTANCE.md`, and each file of a split ledger, in `.gitattributes`.

Register it where Git runs the merge, and mark the table files. Run it from a directory where `lute` resolves.

```sh
git config merge.rows.driver "lute run <path>/tools/merge-rows.luau %O %A %B %P"
echo 'docs/checklists/*.md merge=rows' >> .gitattributes
```

The driver reads the base, ours and theirs files, writes the result over ours, and exits 0 when nothing conflicts.
It merges as `git merge-file` does, then looks at each conflicting hunk. A hunk made only of table rows is resolved by key.

- A row changed on one side takes that side's version. A row both sides changed identically is kept once.
- A row added on one side is kept. A row removed on one side is dropped when the other side left it unchanged.
- A row changed on both sides differently, or removed on one side and changed on the other, stays a conflict.
- A hunk with text outside a table, or with an empty or repeated first cell, stays a conflict.

A conflict leaves the usual markers in the file, prints the path, and exits 1. Resolve it, `git add` the file and continue.
`RowMerge.merge(base, ours, theirs, threeWay)` in `tools/lib/row-merge.luau` does the merge. `threeWay` returns
`git merge-file --diff3` output for the three texts at the marker width it is given. It returns `{ text, conflicts }`.
