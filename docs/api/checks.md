# Source check reference

## Shared setup

Examples use the `execute` alias from [package install](../../README.md#optional-package-install). Your code supplies config and Git/filesystem/clock/process functions; host errors and invalid Luau patterns propagate unless noted. `CommandResult` has `exitcode`, `stdout`, `stderr`, optional `signal`, `timedOut`. Selecting checks only lists them. See `examples/scoped-checks.luau` and `*.verify.luau` specs in the checkout.

## Call scanner

Text scanner (no Luau parser) that skips strings, long brackets, and comments; 1-based byte positions. Type: `CallScanner.Call`.

| Export | Behavior |
| --- | --- |
| `CallScanner.skipQuoted(source, index) -> number` | Position after closing quote (or `#source + 1`). |
| `CallScanner.skipLong(source, index) -> number?` | Position after long bracket at `index`, or `nil`. |
| `CallScanner.skipComment(source, index) -> number` | Position after line/block comment at `index`. |
| `CallScanner.literalBytes(body) -> number` | Byte count of string body after escape decoding. |
| `CallScanner.splitTop(text) -> { string }` | Splits arguments at top-level commas outside quotes/brackets. |
| `CallScanner.topLevel(expression) -> string` | Keeps top-level operators, drops nested text, replaces top-level quoted strings with `S`. |
| `CallScanner.wholeCall(expression, prefix) -> { string }?` | Argument texts if whole expression is one call starting with `prefix`, else `nil`. |
| `CallScanner.functionDefinitions(source) -> { [number]: boolean }` | Marks `.` / `:` positions in function declarations. |
| `CallScanner.findCalls(source, needle) -> { Call }` | Calls matching `needle` (e.g. `:Mark(`) outside strings/comments, skipping declarations. |
| `CallScanner.findReferences(source, member) -> { number }` | Positions of `.member` outside strings/comments, skipping declarations and type queries. |
| `CallScanner.lineOf(source, position) -> number` | 1-based line number for byte `position`. |

## Scoped checks

Each `ScopedChecks.Group` has `name`, Luau patterns `paths` and `specs`, and `checks` command arrays. `ScopedChecks.Selection` holds matching `groups` (declaration order), sorted `specs`, and deduplicated `checks`.

| Export | Behavior |
| --- | --- |
| `ScopedChecks.matches(path, patterns) -> boolean` | True if `path` matches any pattern. |
| `ScopedChecks.touched(paths, groups) -> { Group }` | Groups matching at least one changed path. |
| `ScopedChecks.unowned(paths, groups) -> { string }` | Changed paths matching no group, in input order. |
| `ScopedChecks.select(paths, groups, candidateSpecs, keep?) -> Selection` | Matching groups, filtered specs (`keep`), and distinct checks. |

## Impacted groups

Selects Luau check groups reachable from changed paths. `Group`: `{ name, entries, reads? }`. `Source`: `{ read, aliases, links? }` (`ImpactedGroups.Links` returns extra linked files, `dir/` prefixes, or virtual names).

| Export | Behavior |
| --- | --- |
| `ImpactedGroups.select(paths, groups, source) -> ({ string }, { [string]: string })` | Affected group names in declaration order and map to selecting changed path. Follows `reads`, entries, string requires (`./`, `../`, `@self`, case-insensitive aliases -> `.luau`, `.lua`, `/init.luau`, `/init.lua`; missing targets count all four), and `links`. Reads each file at most once. |
| `ImpactedGroups.linked(source, links) -> Source` | Returns `source` extended with additional `ImpactedGroups.Links` functions. |
| `ImpactedGroups.requires(text) -> { string }` | String arguments of `require` calls in source order. |

## Impact inputs

Extra `ImpactedGroups.Links` providers for [impacted groups](#impacted-groups) and [unit reuse](#check-reuse):

| Export | Behavior |
| --- | --- |
| `ProjectLinks.links(read, paths)` | Follows `*.project.json` to mounted files and Luau files to quoted project paths. Throws on unreadable project. |
| `ProjectLinks.mounts(project, text, paths)` | Mounted files of one Rojo project (resolves `$path`, applies `globIgnorePaths`, follows nested projects; links empty mounts by name). |
| `ScanRoots.links(read)` | Follows files to directories listed in `local SCAN_ROOTS = { ... }`. |
| `ScanRoots.declared(text)` | Declared directories, or `nil` and `scan_roots_invalid` / `scan_root_invalid:<root>`. |
| `ScanRoots.problem(text, scanners)` | Returns `scan_roots_missing:<name>` if a file calls a scanner without `SCAN_ROOTS`. |
| `PinLinks.source(source, lock, folders?)` | Links files to `pin:<alias>` for required packages (`folders` maps vendored dir to alias). |
| `PinLinks.changed(before, after)` | Returns `pin:<alias>` for direct packages whose entry or dependency entry changed between two locks. |
| `PinLinks.values(lock)` | Text behind each package name in `lock`. |

## Check reuse

Skip passing checks across clean checkouts using `git(args) -> (ok, stdout)` and `Store` (`read`, `write`, `list`, `remove`). Names must be plain. Passes recorded before v0.57.0 never count (also in [background checkout check](release.md#join-a-background-checkout-check)).

- `config-source`: `new(read)` builds an [impacted groups](#impacted-groups) `Source` from `.config.luau` (caches reads/misses, drops `~` aliases); `aliases(text)` parses aliases alone.
- `pass-records`: Whole-group reuse per Git tree (`key(git, fresh)` -> tree ID on clean checkout; `hit(records, key, group, runtime)`; `record`; `prune(records, now)` removes trees older than `keepSeconds`).
- `unit-reuse`: Per-unit reuse across commits (`commit`, `tree(source, kind, tracked, vendored?)`, `kind`, `tracked`, `plan(lookup)` -> `{ skips, causes, stamps }`, `record` keeping newest `keep` within `keepSeconds`). Rows sharing a `fixture` run together or not at all.

Caller duties for `plan` (breaking either reuses stale passes):
1. **Name paths arriving as data** (from files, env, commands, computed `require`) via unit `entries` or `source.links`.
2. **Include env vars and external inputs** (e.g. tool versions) in `runtime`.

Unit dependencies cover entries, requires, links, and quoted paths in Luau source. Paths include `"docs/guide.md"` (existing or absent, root/relative), `"docs/samples"` (subtree), `"docs"` (entry-only; use `"docs/"` or link elsewhere), literal concatenations/formats (`"docs/" .. name`), paths in command/flag strings, wildcards (`"docs/*.md"` -> parent dir), and scripts (`"lute run tools/check.luau"` -> script file only). Fingerprint hashes `runtime`, links, used aliases, and untracked/ignored files via `hash(git, read, masks, inline)`.

## Register limit

Prepends `RegisterLimit.UNOPTIMIZED` before compiling to catch register overflows. Type: `RegisterLimit.Config` (`label`, `roots`, `include`, `exclude`, `compile`).

| Export | Behavior |
| --- | --- |
| `RegisterLimit.UNOPTIMIZED` | Prefix disabling compiler optimization. |
| `RegisterLimit.shipped(config, host) -> { string }` | Sorted files under existing `roots` matching `include` and not `exclude`. |
| `RegisterLimit.check(files, read, config, report) -> number` | Compiles each file, reports `<label>: FAIL <path>: <first line>` and summary; returns 0 if all compile else 1. |

## Silent fallbacks

Flags `lookup-or-literal`, `discarded-pcall`, and `display-empty-fallback`. Types: `SilentFallbacks.Hit`, `SilentFallbacks.Entry`, `SilentFallbacks.Config`, `SilentFallbacks.File`, `SilentFallbacks.Input`. Allowlist `Entry` needs `path`, `rule`, `snippet`, `disposition` (`authored` or `pending`), and `reason` (>= 20 chars).

| Export | Behavior |
| --- | --- |
| `SilentFallbacks.normalize(text) -> string` | Collapses whitespace and caps at 160 bytes. |
| `SilentFallbacks.lintFile(path, contents, config) -> { Hit }` | Findings for one file in line order (skips comments). |
| `SilentFallbacks.lint(files, entries, config) -> ({ Hit }, { Entry })` | Unallowed hits (sorted) and unused entries. |
| `SilentFallbacks.unreasoned(entries) -> { Entry }` | Entries with short reason or unknown disposition. |
| `SilentFallbacks.pending(entries) -> { Entry }` | Entries with `pending` disposition. |
| `SilentFallbacks.selectEntries(entries, roots, selected) -> { Entry }` | All entries (`selected=false`) or only under `roots`. |
| `SilentFallbacks.check(input, report) -> number` | Validates allowlist, scans files, prints pending/failures; returns 0 or 1. |
| `SilentFallbacks.checkRoots(selection, policy, host, read, report)` | Runs check on selected roots (or all configured roots if empty). |

## Attribute access

Configure `extensions/luau/attribute-access` via `AttributeAccess.configure(policy)` (string limit, bounded calls, protected receivers/names, excluded paths). Use `lintFile` for one file or `lint(files, exemptions, read)` to resolve constants across files and flag stale exemptions.

## Source scan

Depth-first file walker (`kind` values `file`/`dir`) and allowlist reconciler. Types: `SourceScan.Host` (`exists`, `kind`, `children`), `SourceScan.Reconciled`.

| Export | Behavior |
| --- | --- |
| `SourceScan.normalize(text, limit) -> string` | Trims, collapses whitespace runs to one space, caps at `limit` bytes. |
| `SourceScan.matchesAny(text, patterns) -> boolean` | True if `text` matches one of the Lua patterns. |
| `SourceScan.inRoots(path, roots) -> boolean` | True if `path` equals or lies under a root. |
| `SourceScan.collect(roots, host, pattern) -> { string }` | Files under existing `roots` matching `pattern` in name order. |
| `SourceScan.reconcile<Hit, Entry>(hits, entries, hitKey, entryKey) -> Reconciled<Hit, Entry>` | Unmatched hits (input order) and unused entries. |

## Repository checks

Run from repo root; each prints file/line findings and exits nonzero on failure.

| Command | Checks | Flags |
| --- | --- | --- |
| `tools/check-license.luau` | Exact MIT text under copyright line | `--holder=<line>`, `--file=<path>` |
| `tools/check-comments.luau` | Only compiler/lint directives and license notices | `--allow=<pat>`, `--license=<frag>`, `--suffix=<.ext>` |
| `tools/check-leakage.luau` | No product asset/place/universe IDs | `--deny=<pat>=<why>`, `--exclude=<path>`, `--allow=<path>=<lit>` |
| `tools/check-links.luau` | Relative Markdown links and heading anchors | `--packed` checks `lute pkg publish --list` |
| `tools/check-no-any.luau` | `--!strict`, no explicit `any`, no `::` casts | None |

`tools/checks-policy.luau` ships default leakage rules and `boundary` rules (register via `require("@verify/src/checks/boundary-lint")`).

The link check accepts a fragment that names a Markdown heading or an `<a id="...">` or `<a name="...">` anchor written on one line. It ignores anchors in code and comments.

## Analysis ratchet

`tools/lib/analysis-ratchet` lets a project with existing type errors refuse new ones.

- `AnalysisRatchet.analyze(run, log, attempts?)` repeats a crashed analyzer up to 3 times. `finished` is false after a crash, an `[ERROR]` line or a failure without diagnostics, so treat that result as unproven.
- `AnalysisRatchet.errors(output, scope?)` counts distinct type and syntax errors by file relative to `scope.root`.
- `AnalysisRatchet.growth(candidate, baseline)` lists files with more errors. Fail the check when it is not empty.
- `AnalysisRatchet.fresh(output, root, baseline, baselineRoot)` returns the diagnostics absent from the baseline.
- `AnalysisRatchet.ceiling(count, contents, previous?)` checks a recorded repository limit and refuses to raise it.
- `AnalysisRatchet.needsBaseline(candidate, limit)` returns false when `candidate` is clean or `limit == 0`, avoiding unnecessary baseline runs.
- `AnalysisRatchet.withBaselineWorktree(options, work)` locks and reuses `<git-common-dir>/execute-ratchet-baseline` via detached checkout instead of copying files.

## Derived outputs

`tools/lib/derived-cache` regenerates files only when their inputs change and shares results between worktrees.

A `DerivedCache.Unit` names its outputs and generator commands. `DerivedCache.digest(unit, inputs, tools, hash)` binds them to the input digests and tool versions. List every input there, because an omitted one leaves a stale output unnoticed.
`DerivedCache.run(host, cache, mode, stages, digestOf)` runs stages in order and the units of each stage concurrently:

| Mode | Behavior |
| --- | --- |
| `ensure` | Keeps a current output, restores a cached one or builds it |
| `check` | Reports `stale` without writing |
| `rebuild` | Builds every unit |

A failed unit leaves no output or stamp, and later stages do not start. A unit owns everything in its optional `directory`, so extra files there are removed. `seed` writes placeholder contents that the generator must replace.

## Feature matrix

`tools/lib/feature-matrix` audits a feature table whose columns need their own rules. Use the simpler [feature map](product-kit.md#feature-map) when acceptance rows, a check and source paths are enough.

`FeatureMatrix.audit(files, ids, matrix)` finds tables with your exact columns, runs each column's `check`, and maps the `ids` column to acceptance rows.
The report holds `coverage` by row, `unmapped` rows, `gaps` and `findings`. Decide in your command which of them fail.

## Agent instruction audit

`CheckAgentic` runs [check-agentic](../../tools/check-agentic.luau) on a policy file; see [AGENTIC-STANDARD.md](../AGENTIC-STANDARD.md).

## Bloat check

`CheckBloat` runs [check-bloat](../../tools/check-bloat.luau) from the repository root on a policy file, `tools/bloat.policy` by default. It reads tracked and new files, skips ignored and binary ones, caches per-file summaries in `<git-dir>/execute-bloat-cache.json` (bypass with `EXECUTE_BLOAT_FRESH=1`), and exits nonzero on any finding.

```sh
lute run <execute>/tools/check-bloat.luau tools/bloat.policy
```

The policy is a Luau file that returns one table. It runs without globals or `require`. Set at least one section besides `exclude`:

```lua
return {
	exclude = { "pkg.lock.luau", "vendor/" },
	files = {
		{ match = "**/*.verify.luau", lines = 500 },
		{ match = "**/*.luau", lines = 400 },
		{ match = "docs/", lines = 200 },
	},
	ratchets = { ["src/legacy.luau"] = 912 },
	trees = { ["."] = 20000, docs = 1500 },
	literals = { match = { "**/*.luau" }, minLines = 250, share = 0.45, exempt = { "generated/" } },
	dates = { match = { "docs/" }, exempt = { "docs/history.md" } },
}
```

A path rule is an exact path, a directory ending in `/`, or a glob where `*` stays inside one folder and `**` crosses folders.

| Section | Refuses | Finding |
| --- | --- | --- |
| `files` | A file longer than the first rule that matches it | `file-ceiling` |
| `ratchets` | Growth of a listed file, which replaces its `files` ceiling | `ratchet-growth` |
| `ratchets` | A count left above the file's size, or an entry the file no longer needs | `ratchet-stale` |
| `trees` | A directory total over its ceiling; `.` is the whole repository | `tree-ceiling`, `tree-empty` |
| `literals` | A file of `minLines` or more where over `share` of nonblank lines are a bare `key = literal` or a lone brace | `literal-share` |
| `dates` | An ISO calendar date outside fenced or inline code | `dated-entry` |

To adopt it, set the ceilings you want and run the command. Record each reported file you cannot split yet under `ratchets` at its printed count. The run prints every tree total for choosing `trees`. A policy edit can still raise a number, so review those edits.
Replace a dumped table with rows from a typed positional constructor or codec. Exempt only files that a generator writes.

## Row merge driver

`tools/merge-rows.luau` (`RowMerge.merge(base, ours, theirs, threeWay) -> { text, conflicts }` in `tools/lib/row-merge.luau`) merges Markdown tables keyed by first cell (e.g. `ACCEPTANCE.md`).

```sh
git config merge.rows.driver "lute run <path>/tools/merge-rows.luau %O %A %B %P"
echo 'docs/checklists/*.md merge=rows' >> .gitattributes
```

After `git merge-file --diff3`, conflicting hunks containing only uniquely-keyed table rows merge per key (one-sided edits/adds/deletes apply; identical edits deduplicate; conflicting edits or non-table/duplicate-key hunks remain conflicts and exit 1).
