# Release reference

## Channel promotion

`promotion.sequence(spec)` runs each channel stage in order. Before each stage it checks clean checkout, head/remote match (or `contains(ancestor, descendant)` via `onRemote`/`pinnedRemote`), and optional `admit(channel)`. After each stage it verifies `published(channel)` from the journal. Refusals: `clean_primary_source_required`, `sequence_source_changed`, `sequence_not_admitted`, `sequence_publication_unproven`.

`promotion.supervise(command, supervision)` runs a stage child and monitors `beatPath` (`encodeBeat({ pid, at, phase, budget })`) every 2s, killing silent trees via `killTree` ([`LaneProcess.killTree`](modules.md#toolsliblane-processluau)) and returning nonzero + stall reason. `stopPath`/`SIGINT`/`SIGTERM` calls `interrupted` and exits 143/130. Optional flags: `pidPath` (records stage PID via `/bin/sh`), `parentAlive()` (returns `parent_lost` on false), `onStall(pid)` (60s hook before kill), `capture` (captures stdout/stderr via files).

Helpers: `bounded(call, seconds, log?)` (cancels yielding call at limit with `bounded_timed_out:<n>s`), `boundedRead`, `parallel` (throw -> exit 127), `pruneCheckouts(host, prefix, keep)`, `sourceEntries`, `resolveLfs`.

`release-journal`: `record(store, canonical, commit, status, bytes, observation, digest)` writes immutable `<target>.<commit>.<status>.json`, reads back, then updates `<target>.json` (differing `HOLD`/`REFUSED`/`AMBIGUOUS` observations use digest suffixes). `write`/`writeOnce`/`writeOnceDocument` return `receipt_write_failed`, `receipt_readback_failed`, or `immutable_receipt_exists`. `landedSince(attemptedAt, updateTime)` checks if destination updated after pending attempt. See [journal retention](#journal-retention) and [release verdicts](#release-verdicts).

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
