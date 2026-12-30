# Release reference

## Channel promotion

`promotion.sequence(spec)` runs each channel stage in order. Before each stage it checks clean checkout, head/remote match (or `contains(ancestor, descendant)` via `onRemote`/`pinnedRemote`), and optional `admit(channel)`. After each stage it verifies `published(channel)` from the journal. Refusals: `clean_primary_source_required`, `sequence_source_changed`, `sequence_not_admitted`, `sequence_publication_unproven`.

`promotion.cachedRemote(remote, ttlSeconds?, clock?)` wraps a remote reader and reuses its revision for `ttlSeconds` (default 30). It never keeps a missing revision or a problem. A trunk change can stay unseen for that long, so pass the uncached reader where a stage needs the current trunk.

`promotion.supervise(command, supervision)` runs a stage child and monitors `beatPath` (`encodeBeat({ pid, at, phase, budget })`) every 2s, killing silent trees via `killTree` ([`LaneProcess.killTree`](lane-modules.md#toolsliblane-processluau)) and returning nonzero + stall reason. `stopPath`/`SIGINT`/`SIGTERM` calls `interrupted` and exits 143/130. Optional flags: `pidPath` (records stage PID via `/bin/sh`), `parentAlive()` (returns `parent_lost` on false), `onStall(pid)` (60s hook before kill), `capture` (captures stdout/stderr via files and appends the runner's own reason on exit 124 or 127).

Helpers: `bounded(call, seconds, log?)` (cancels yielding call at limit with `bounded_timed_out:<n>s`), `boundedRead`, `parallel` (throw -> exit 127), `pruneCheckouts(host, prefix, keep)`, `sourceEntries`, `resolveLfs`.

`release-journal`: `record(store, canonical, commit, status, bytes, observation, digest)` writes immutable `<target>.<commit>.<status>.json`, reads back, then updates `<target>.json` (differing `HOLD`/`REFUSED`/`AMBIGUOUS` observations use digest suffixes). `write`/`writeOnce`/`writeOnceDocument` return `receipt_write_failed`, `receipt_readback_failed`, or `immutable_receipt_exists`. `landedSince(attemptedAt, updateTime)` checks if destination updated after pending attempt. See [journal retention](#journal-retention) and [release verdicts](#release-verdicts).

## Release pipeline

`tools/lib/release-pipeline` takes one commit through your ordered channels and can resume after a crash or a hold.
It joins [channel promotion](#channel-promotion), the release journal and [release candidates](#release-candidates). You supply every host operation in `ReleasePipeline.Pipeline`.

`ReleasePipeline.run(pipeline, channel, commit, reason)` works inside your `lock` in this order:

1. Runs the `preflight` checks and stops at the first problem.
2. Resumes the retained record. Without one, the first channel calls `freeze(commit)` and a later channel copies the files of the channel before it, which must be published and `banked`.
3. Calls `verify(record)`, saves the record, then calls `publish(record, target)` for each target without a version. It saves after each upload.
4. Verifies again, requires `banked(record)` to return nil and marks the record `published`.
5. Calls the optional `retain` hook. A failure there is logged and never fails the release.

`publish` must journal its own intent and refuse an uncertain retry, as [prepared publish](roblox.md#prepared-publish) does. `uploads` limits concurrent uploads and defaults to 1.

| Phase | Meaning | Next run |
| --- | --- | --- |
| `frozen` | Nothing is uploaded | Resumes |
| `held` | At least one target has a version | Uploads the missing targets, or finishes banking |
| `published` | Every target is uploaded and banked | Refuses with `pipeline_already_published` |

Each save writes the commit's `retained` path before the channel's `active` path, so an interrupted save resumes from the retained record.
Refusals: `pipeline_record_{invalid,mismatch,unsaved}`, `pipeline_commit_repeated`, `pipeline_targets_changed`, `pipeline_promotion_{missing,unproven}`, `pipeline_publish_{refused,threw}` and `pipeline_{channel_unknown,reason_missing,commit_invalid}`.

- `ReleasePipeline.preview(pipeline, channel, commit, files?)` is the dry run. It lists the targets left and the files that differ from the published record without locking, writing, freezing or uploading.
- `ReleasePipeline.sequence(sequence, extended?)` runs `Promotion.sequence` beside a [background check](#join-a-background-checkout-check). A known failure stops the next stage, and the check is always settled.
- `ReleasePipeline.checkout(git, exists, root, commit)` resets a detached worktree to the commit and deletes its untracked files. It refuses the primary checkout with `release_checkout_primary`.
- `ReleasePipeline.fingerprint(git, root, digest)` detects a checkout that changed while a check ran.

## Release candidates

`tools/lib/release-candidate` freezes a checkout for [place transactions](roblox.md#publish-several-places-as-one-transaction). Types: `ReleaseCandidate.Candidate`, `ReleaseCandidate.Reader`, `ReleaseCandidate.Run`.

- `ReleaseCandidate.reader(root, run, digest) -> Reader`: Git reader + file digester.
- `ReleaseCandidate.freeze(reader, paths) -> (Candidate?, string?)`: Records commit and digests of listed ignored/built files.
- `ReleaseCandidate.problem(candidate, reader) -> string?`: Returns `nil` or `candidate_checkout_unreadable`, `candidate_commit_changed:<commit>`, `candidate_checkout_dirty` (includes `assume-unchanged`/`skip-worktree`), `candidate_file_missing:<path>`, `candidate_file_changed:<path>`.

## Journal retention

`ops-retention.run(root, policy, dryRun, completed?)` prunes old proven journal files under the release lock, retaining `keep` successful versions, pinning active IDs/evidence, holding unrecognized/ambiguous groups, and deleting publication proof last.

## Release verdicts

`release-verdict(release, verdict, required)` returns `nil` only for a finished passing verdict bound to `target`, `version`, and `commit` with every required check present; otherwise returns a refusal reason.

## Release outcomes

`release-outcome` stores one tab-separated live probe row per release: `record(bytes, release, { result, value? })` (`unproven`, `pass`, `slow`, `refused`; `unproven` never overwrites), `classify(value, slowAfter)`, and `refusal(bytes, limit, reason)` (`release_outcome_unproven:<n>` or `release_outcome_refused:<rel>`; bypassed by nil limit or `fix: <what>` in `reason`).

## Join a background checkout check

`tools/lib/checkout-check`: `join(reader, path, candidate)` waits on a live check and returns a `done` record bound to `source`/`tree`/`root` (plus unchanged checkout fingerprint on pass). `start(worker)` spawns a background check when candidate is ready and host is idle (`failure()`, `settle()`, `close()`).

## Read files from a Git revision

`tools/lib/revision-files`: `new({ read, batch, resolve })` returns `{ read, prefetch }`, caching bytes and misses under 40-char commits via `git cat-file --batch`.

## Read a release journal across retained checkouts

`ReleaseJournal.rooted(roots, host)` returns `{ read, list, create, ensureDirectory }` across active/archive roots, failing on conflicting bytes across roots and writing to the first root.

## Release plan

`tools/lib/release-plan` records what ships, gates, and destinations before acting. Types: `ReleasePlan.Plan`, `ReleasePlan.Gate`, `ReleasePlan.Destination`, `ReleasePlan.Results`, `ReleasePlan.GateResult`.

- `ReleasePlan.create(plan)` validates 40-char commit, summary, ships, gates, destinations, `createdAt` (errors: `release_plan_{commit,created}_invalid`, `release_plan_{summary,ships,destinations}_missing`, `release_plan_{gate,destination}_{invalid,duplicate}:<x>`, `release_plan_destination_id_invalid:<name>`).
- `ReleasePlan.encode(plan)` (deterministic JSON), `ReleasePlan.decode(bytes)` (`release_plan_invalid` or create error), `ReleasePlan.write(store, path, plan)` (via `ReleaseJournal.writeOnceDocument`).
- `ReleasePlan.gate(plan, results, name, passed, detail)` records latest gate result (`release_plan_gate_unplanned:<name>` if unknown).
- `ReleasePlan.problem(plan, results, destination?)` checks required gates and destination (`release_plan_destination_unplanned:<n>`, `release_plan_gate_{unproven,failed}:<n>`). `ReleasePlan.lines(plan, results?)` formats summary lines.

## Phase timing

`tools/lib/phase-timing`: `PhaseTiming.new(host)` (`PhaseTiming.Host`: `{ clock, log? }`) returns a `PhaseTiming.Timer` (`run(name, work)`, `mark(name, seconds, ok)`, `rows()` of `PhaseTiming.Phase`, `total()`, `slowest()`, `summary()`). Formatting: `PhaseTiming.format(phases)`, `PhaseTiming.seconds(value)`, `PhaseTiming.share(value, total)`.

## Ship example

Runnable fake-host examples: `lute run examples/ship.luau` ([ship.luau](../../examples/ship.luau): plan, phase timing, `Promotion.sequence` + `Promotion.supervise`, [publish targets](roblox.md#publish-targets), [smoke](roblox.md#post-publish-smoke)) and `lute run examples/release-single-place.luau` ([release-single-place.luau](../../examples/release-single-place.luau): single-place plan, `PlacePublication.run`, journal, [verdict](#release-verdicts), outcome).

## Working-tree blob IDs

Use `GitBatch.hashWorkingTreeFiles(host, root, paths) -> ({ string }?, string?)` from `extensions/luau/git-batch`.
Supply the same [GitBatch.Host](#frozen-files-and-independent-place-jobs) as for frozen reads. Git receives `-C root`, so a relative root starts at the batch process working directory.

Pass repository-relative file names without dot or parent components. An empty list skips Git.
One `git hash-object --stdin-paths` call hashes each distinct path with Git's working-tree filters.
The returned list contains one blob ID per input in order, including repeats. These IDs use the repository object format.
A missing file or other Git failure returns nil and `working_batch_failed:` with diagnostics. Invalid paths and malformed replies also fail the whole request.

## Frozen files and independent place jobs

Resolve tools once with [ToolBinaries.project](delivery-modules.md#extensionsluautool-binariesluau). Pass its git path to GitBatch and capture its rojo or lute path in each job.

`extensions/luau/git-batch` accepts a `GitBatch.Host` with `git` and `batch(argv, stdin) -> (stdout?, error?)`. Run argv once at the repository root. Preserve binary streams and return nil plus diagnostics on process failure.
For Lute, redirect through private temporary files with positional arguments and remove them on every exit. Git must support `cat-file --batch -Z`.

- `GitBatch.read(host, commit, paths)` returns raw bytes by repository-relative path or nil and a reason. It checks the full commit ID in the same request. Empty lists skip Git.
- `GitBatch.digests(host, commit, paths)` returns lowercase SHA-256 by path in the same form. Both maps use `GitBatch.Contents`.
- `GitBatch.problem(host, commit, expected)` verifies all expected paths in sorted order. It returns nil on success or a reason such as `candidate_file_missing:<path>` or `candidate_file_changed:<path>`.
- `GitBatch.verifyTree(host, commit, expectedTree, expected, extraPaths?)` verifies `commit^{commit}`, `commit^{tree}`, and tracked blob entries in one `cat-file --batch-check -Z` call, then hashes only untracked fallback and `extraPaths` entries via `GitBatch.problem`.
- `GitBatch.remoteRef(host, remote, ref)` returns the commit ID of the exact branch `refs/heads/<ref>` from one `ls-remote --heads` call and fetches no objects. Otherwise it returns nil and a reason such as `remote_ref_missing:<ref>` or `remote_batch_failed:<detail>`.

Use optional `resolve(bytes)` for tracked LFS pointers. Restrict optional `fallback(path)` to known generated inputs in the frozen root. Only missing paths use it. A failed or malformed batch stops verification. Keep checkout and target checks in place.

`extensions/roblox/place-jobs` provides `PlaceJobs.run(places, limit, work)`. Choose a positive integer limit such as 4. Yielding callbacks overlap and every job runs. Each ordered `PlaceJobs.Result` contains `{ ok = true, value }` or a thrown error as `{ ok = false, reason }`.
Check returned domain failures too. Use separate output paths and finish all builds before admitting uploads. Only parallelize independently authorized targets with separate journals. Preserve receipts and reconcile partial publication before retrying. Keep ordered transactions sequential.
