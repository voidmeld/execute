# Release reference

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

Retain successful releases with [journal retention](landing.md#machine-wide-check-slots) and
read automated release checks with [release verdicts](#release-verdicts).

## Journal retention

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

## Join a background checkout check

A release worker can reuse a finished check bound to the same source, tree and worktree. Supply the reader, process liveness probe, wait function, checkout fingerprint and expected success line. Failures retain their diagnostics even when the checkout later changes.

```luau
local Check = require("@execute/tools/lib/checkout-check")
local record = Check.join(reader, resultPath, candidate)
if record and Check.failed(record, reader.passLine) then
	print(record.log)
end
```

Start a background check with `Check.start(worker)`. Supply a candidate reader, checkout fingerprint, scheduler, check command and record writer. The worker waits for a ready candidate and an idle host. Its handle exposes `failure()` for the log of a failed check and `settle()` to finish ownership of the worker.

## Read files from a Git revision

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

## Read a release journal across retained checkouts

```luau
local journal = Journal.rooted({ activeRoot, archiveRoot }, host)
local paths = journal.list("receipts")
local retained = journal.read("receipts/target.json")
journal.ensureDirectory("receipts")
journal.create("receipts/attempt.json", bytes)
```

Supply filesystem operations through `readFile`, `listDirectory`, `createReceipt` and `ensureDirectory`. Use exclusive creation in the host. Reads check each root for disagreeing bytes even when another process adds a copy after listing. Listings retain first-seen order and collapse duplicate names. Creates and directory operations use the first root.
