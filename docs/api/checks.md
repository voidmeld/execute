# Source check reference

## Shared setup

The examples use the `execute` alias from the [package install instructions](../../README.md#optional-package-install).

```luau
local CallScanner = require("@execute/extensions/luau/call-scanner")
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
Each type in a signature belongs to that module. A `CommandResult` contains `exitcode`, `stdout`, `stderr` and the optional `signal` and `timedOut`.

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

A `Source` may also supply `links(path)`, which returns what a file reaches besides its requires: another file, a directory that ends
with `/`, or any other name that a changed path can carry. `ImpactedGroups.Links` is the type of that function. `select` follows links from every file, not only from Luau.

### `ImpactedGroups.linked`

`linked(source: Source, links: { ImpactedGroups.Links }) -> Source`

`linked` returns the source with more links. The [impact inputs](#impact-inputs) below return such functions, and yours can add product knowledge, such as
the project that a test helper starts.

### `ImpactedGroups.requires`

`requires(text: string) -> { string }`

`requires` returns the string arguments of `require` calls in source order.

## Impact inputs

These modules teach [impacted groups](#impacted-groups) and [unit reuse](#check-reuse) about inputs that no `require` shows.

```luau
local lock = assert(read("pkg.lock.luau"))
local source = ImpactedGroups.linked(PinLinks.source(ConfigSource.new(read), lock), {
	ProjectLinks.links(read, paths),
	ScanRoots.links(read),
})
```

| Input | How a check reaches it |
| --- | --- |
| Rojo project | `ProjectLinks.links(read, paths)` follows a `*.project.json` file to each file it mounts, and a Luau file to each project it names in quotes, from the repository root or from its own folder. |
| Scanned directory | `ScanRoots.links(read)` follows a file to each directory in its `local SCAN_ROOTS = { "docs" }` list. |
| Package | `PinLinks.source(source, lock, folders?)` follows a file to `pin:<alias>` for each package it requires. |

`ProjectLinks.mounts(project, text, paths)` returns the mounted files of one project. It resolves `$path` from the project's folder, applies `globIgnorePaths` and follows nested projects.
Pass every tracked path plus the changed ones as `paths`, so that a deleted file still selects its project. A mount without any file is linked by name, so its first file counts too.
Both throw for a project they cannot read.

`ScanRoots.declared(text)` returns the declared directories, or nil and `scan_roots_invalid` or `scan_root_invalid:<root>`. The list may hold only quoted paths inside the repository.
`ScanRoots.problem(text, scanners)` is the lint for it. It returns `scan_roots_missing:<name>` for a file that calls one of your directory readers, such as `fs.listDirectory`, without a list.

`PinLinks.changed(before, after)` compares two texts of the lock file and returns `pin:<alias>` for each direct package whose entry, or whose dependency's entry, changed. Add those names to the changed paths that you give to `select`.
`PinLinks.values(lock)` returns the text behind each name. In `folders`, map a vendored folder to its alias, as in `{ ["packages/ui"] = "ui" }`.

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
only when the same group passed on the same tree with the same runtime string, and `record` stores a pass. A pass that a release before v0.57.0 recorded never counts, here, in `unit-reuse` or in a [background checkout check](release.md#join-a-background-checkout-check).
Those releases could record a pass for a check that a signal ended.
`prune(records, now)` removes tree records older than `keepSeconds` and leaves other directories under `root`.

`unit-reuse` reuses one unit of a group, such as one scenario, after the tree changed. `commit(git, fresh, runtime)` is
the head commit of a clean top-level checkout. `tree(source, kind, tracked, vendored?)` describes the checkout.
Its `kind`, from `kind(top, probe)`, reports `file` or `dir` for paths under the listed top-level names. `tracked`
comes from `tracked(git)`. `vendored = { prefix, pins }` makes a vendored file depend on the pin files, not its text.

`plan(lookup)` decides which units may skip. Before you use it, take on two duties that it cannot check. Break either one and it reuses a stale pass:

- **Name each path that arrives as data.** A path read from a file, an environment variable or a command's output appears in no source text, and neither does a module that a computed `require` loads. Add it to the unit's `entries`, or return it from the source's `links`.
- **Put each environment variable that a unit reads into `runtime`.** The same goes for any other outside input, such as a tool's version.

`plan` takes `records` (with `keep`), `group`, `runtime`, `commit`, `rows`, `tree`, `git` and `hash`. It returns, per row
`{ unit, entries, fixture? }`, the recorded commit to reuse in `skips`, the first changed dependency in `causes`, and
the `stamps` to record after a pass. Rows that share a `fixture` run together or not at all. After a pass,
`record(records, group, unit, commit, stamp, now)` keeps the newest `keep` records per unit within `keepSeconds`.

A unit is reused when a record with the same fingerprint exists at a commit since which none of its dependencies changed.
It depends on its entries, on everything they reach through requires and links, and on the paths that those Luau files name:

| In the source text | The unit depends on |
| --- | --- |
| `"docs/guide.md"` | That file, also when it does not exist yet. The path counts from the root and from the file's own folder. |
| `"docs/samples"` | Every file under that directory. |
| `"docs"` | Every file under it when an entry says so. In any other file a single word is too often no path, so write `"docs/"` or add a link. |
| `"docs/" .. name`, `` `docs/{name}.md` `` or `("notes-%s.md"):format(name)` | Every file that the literal parts can match. |
| `"cat docs/guide.md"`, `"--config=docs/guide.md"` or a list with a path on each line | Each path in it, as if it stood alone. |
| `"docs/*.md"` or a pattern such as `"^docs/.+%.md$"` | Every file under the last directory before the first wildcard. |
| `root .. "/" .. path` or `name .. ".md"` | Nothing by itself. The caller that supplies `path` is scanned too, and names it there. |
| `"."`, `"./"` or `"*.md"` | Nothing. Add an entry for what the unit reads there. |
| `"lute run tools/check.luau"` | That script alone, not what it requires. Add the script to the unit's `entries` to follow it. |

A file that only your `source` supplies, with no file on disk, adds its requires and links but no named paths.
The fingerprint holds `runtime`, the set of links, the aliases that the unit requires through, and `hash(git, read, masks, inline)` of each untracked or ignored file that the unit reaches or names. Files in a top-level dot-directory count only when named one by one.
A unit without entries, or with an entry that is no file, always runs.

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

## Attribute access

Configure `extensions/luau/attribute-access` with the permitted string length,
bounded functions, protected receiver names and attribute keys, and excluded
paths. Use `lintFile` for editor findings or `lint(files, exemptions, read)`
to resolve constants across a selection and report stale exemptions.

`SilentFallbacks.checkRoots(selection, policy, host, read, report)` runs the
silent-fallback check on selected roots. An empty selection checks the full
configured roots and their exemptions. `AttributeAccess.configure(policy)`
returns file, corpus and reporting entry points for the same source host.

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

## Repository checks

These commands check a whole repository and take the consumer's values as flags. Run each from the repository root.
Every one prints its findings as file and line, and exits nonzero on a finding.

| Command | What it checks | Flags |
| --- | --- | --- |
| `tools/check-license.luau` | The license file is the exact MIT text under your copyright line. | `--holder=<copyright line>`, `--file=<path>` |
| `tools/check-comments.luau` | Luau sources hold no comment except compiler directives, lint directives and license notices. | `--allow=<Luau pattern>`, `--license=<fragment>`, `--suffix=<.ext>`, each repeatable |
| `tools/check-leakage.luau` | Tracked text holds no product asset, place or universe identifier. | `--deny=<Luau pattern>=<why>`, `--exclude=<path>`, `--allow=<path>=<literal>`, each repeatable |
| `tools/check-links.luau` | Relative Markdown links and heading anchors resolve. | `--packed` checks the files `lute pkg publish --list` names |
| `tools/check-no-any.luau` | Luau sources use no explicit `any` and no type assertion. | None |

`--holder` defaults to Execute's own line, so a consumer always passes it. A `--license` flag replaces the default notice fragments.
The leakage rules ship in `tools/checks-policy.luau`, which also exports the `boundary` rules that keep a portable core free of engine globals.
To hold one of your own folders to those rules, register a lint rule file with these three lines:

```luau
local create = require("@verify/src/checks/boundary-lint")
local Policy = require("@execute/tools/checks-policy")
return create({ { root = "src/core", exclude = "%.verify%.luau$", rules = Policy.boundary } })
```

The product kit's `tools/check.luau` runs the comment, type, link, agentic and feature checks; add the license and leakage commands there when the product needs them.

## Agent instruction audit

`CheckAgentic` runs the [policy checker](../../tools/check-agentic.luau) against the current
checkout. Pass the policy file as its single argument. The [standard](../AGENTIC-STANDARD.md)
defines the policy fields, diagnostics and review criteria.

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
