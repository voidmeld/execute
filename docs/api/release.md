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
`clean_primary_source_required`, `sequence_source_changed`, `sequence_not_admitted` or `sequence_publication_unproven`.

Run each stage in a child process with `promotion.supervise(command, supervision)` when a stage can hang.
The child writes heartbeats to `beatPath` with `encodeBeat({ pid, at, phase, budget })`, naming the process
tree that owns the current phase and how long that phase may stay silent. The supervisor kills that tree
through `killTree` once the phase stays silent past its budget and returns the child's result with the
stall reason, so the caller can print where to resume. A stage that it found silent never returns exit code 0. Creating `stopPath`, `SIGINT` or, when `terminate`
is set, `SIGTERM` calls `interrupted(code)` and exits with 143 or 130 while the child keeps running for
reconciliation.

A heartbeat names a process only once the stage writes one. Set `pidPath` to a scratch file, and the supervisor starts
the command through `/bin/sh`, which records the stage's own process ID there. A stall then ends the stage's
whole tree as well as the phase's, even when the stage never wrote a heartbeat. Use
[`LaneProcess.killTree`](modules.md#toolsliblane-processluau) as `killTree` on a POSIX host. A failed kill is tried again
every two seconds. These options are off by default:

| Option | What it adds |
| --- | --- |
| `pidPath` | A scratch file for the stage's process ID, so any command can be ended. |
| `parentAlive()` | Asked every two seconds. `false` ends the trees and returns `parent_lost` as the reason, so no stage outlives the process that wanted it. `nil` or an error means unknown and changes nothing. |
| `onStall(pid)` | Runs once before a silent tree is killed, for example to save process samples. It gets the stage's process ID when `pidPath` is set and the phase's otherwise. It has 60 seconds, and an error in it does not stop the kill. |
| `capture` | Returns the child's output in the result, up to the point it ended, instead of passing it through. The output goes to files beside `beatPath` meanwhile, so a process that outlives the stage cannot delay the result. |

Limit one call with `bounded(call, seconds, log)`. It returns the call's value, `nil` and the error text, or `nil` and
`bounded_timed_out:<seconds>s`. It cancels a call that is still waiting at the limit, so its later steps never run.
A request already sent may still complete, so read the destination back after a timed-out write. A child process the
call started keeps running; give that command its own timeout. `log` gets a line every 30 seconds while it waits.
A call that never yields, such as a busy loop, cannot be interrupted.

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

Retain successful releases with [journal retention](#journal-retention) and
read automated release checks with [release verdicts](#release-verdicts).

## Release candidates

A release should upload the files that were checked. `release-candidate` freezes a checkout and reports the first thing that moved.
Give the candidate to a [place transaction](roblox.md#publish-several-places-as-one-transaction), which checks it once and then uploads only the bytes that it retained.

```luau
local ReleaseCandidate = require("@execute/tools/lib/release-candidate")
local reader = ReleaseCandidate.reader(checkout, process.run, digestFile)
local candidate, problem = ReleaseCandidate.freeze(reader, { "build/lobby.rbxl" })
```

| Function | What it does |
| --- | --- |
| `ReleaseCandidate.reader(root, run, digest) -> Reader` | Reads the checkout at `root` with Git. `digest(path)` returns the digest of a file, or nil when it is missing. |
| `ReleaseCandidate.freeze(reader, paths) -> (Candidate?, string?)` | Returns the commit and the digest of each path, or nil and a reason. List ignored files that the release uses, such as built places. Git covers the rest. |
| `ReleaseCandidate.problem(candidate, reader) -> string?` | Returns nil while the checkout still matches, or the first of the reasons below. |

The reasons are `candidate_checkout_unreadable`, `candidate_commit_changed:<commit>`, `candidate_checkout_dirty`, `candidate_file_missing:<path>` and `candidate_file_changed:<path>`.
A checkout is dirty when Git lists any change or untracked file, or when a file is marked `assume-unchanged` or `skip-worktree`, which hides its changes. `ReleaseCandidate.Candidate` is `{ commit, files }`, `ReleaseCandidate.Reader` is `{ commit, clean, digest }`, and `ReleaseCandidate.Run` has the type of `process.run`.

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

## Release plan

Write a plan before acting, so the journal says what ships, which gates must pass and where it may go.
`ReleasePlan.create(plan)` takes a `ReleasePlan.Plan`: the full 40-character lowercase commit, a summary,
the `ships` list, the gates, the destinations and `createdAt` in whole epoch seconds from your clock.
A `ReleasePlan.Gate` has a `name` and a `required` flag. A `ReleasePlan.Destination` has a `name` and an
optional `universeId`, `placeId` and `channel`. It returns a copy of the plan, or `nil` and one of:

- `release_plan_commit_invalid`, `release_plan_summary_missing`, `release_plan_ships_missing` or
  `release_plan_created_invalid`
- `release_plan_gate_invalid:<index>` for a blank gate name, or `release_plan_gate_duplicate:<name>`
- `release_plan_destinations_missing`, `release_plan_destination_invalid:<index>` for a blank name or channel,
  `release_plan_destination_duplicate:<name>`, or `release_plan_destination_id_invalid:<name>` for an id that
  is not a positive decimal string

```luau
local ReleasePlan = require("@execute/tools/lib/release-plan")
local plan = assert(ReleasePlan.create({
	commit = commit,
	summary = "Shorter first join",
	ships = { "join handshake" },
	gates = { { name = "checks", required = true }, { name = "lint", required = false } },
	destinations = { { name = "staging", universeId = "1001", placeId = "2001" } },
	createdAt = now(),
}))
assert(ReleasePlan.write(store, planPath, plan) == nil)
local results = ReleasePlan.gate(plan, nil, "checks", true, "all specifications passed")
local held = ReleasePlan.problem(plan, results, "staging")
```

`ReleasePlan.encode(plan)` returns JSON text with a fixed field order, so equal plans give equal bytes.
`ReleasePlan.decode(bytes)` returns the plan, or `nil` and `release_plan_invalid` for text that is not a plan
or carries an unknown field. A decoded plan that breaks a rule returns that rule's `create` reason instead.
`ReleasePlan.write(store, path, plan)` stores the encoded plan through `ReleaseJournal.writeOnceDocument` with
your journal store. Writing the same plan again returns `nil`. A different plan at that path returns
`immutable_receipt_exists`, and a failed write or read returns `receipt_write_failed` or `receipt_readback_failed`.

Keep gate results in memory or beside the plan; the plan itself never changes.
`ReleasePlan.gate(plan, results, name, passed, detail)` returns a new `ReleasePlan.Results` map holding one
`ReleasePlan.GateResult` per gate, and the latest result for a gate replaces the earlier one. A name the plan
does not list also returns `release_plan_gate_unplanned:<name>` and records nothing.
`ReleasePlan.problem(plan, results, destination?)` returns `nil` only when every required gate has a recorded
pass and the named destination is planned. Otherwise it returns `release_plan_destination_unplanned:<name>`,
`release_plan_gate_unproven:<name>` or `release_plan_gate_failed:<name>`, naming the first such gate in plan order.
An optional gate never holds a release. Return the reason from `admit` in `Promotion.sequence`.
`ReleasePlan.lines(plan, results?)` returns one line each for the commit, summary, shipped item, gate and destination.

In the Execute source checkout, see `tools/release-plan.verify.luau` for the executable specification.

## Phase timing

Time each phase of a long command to see where a release spends its minutes.
`PhaseTiming.new(host)` takes a `PhaseTiming.Host` with your `clock` in seconds and an optional `log`
function, and returns a `PhaseTiming.Timer`. The module reads no clock of its own.

```luau
local PhaseTiming = require("@execute/tools/lib/phase-timing")
local timer = PhaseTiming.new({ clock = os.clock, log = print })
local artifact = timer.run("build", build)
timer.mark("upload", uploadSeconds, true)
print(timer.summary())
```

`timer.run(name, work)` logs `phase <name> started`, calls `work` and returns its values. It then logs
`phase <name> passed in 1.2s`, or `phase <name> failed in 1.2s` before raising the same error again.
`timer.mark(name, seconds, ok)` adds a phase measured elsewhere; it raises on an empty name or a duration
that is not finite, and counts a negative duration as zero. `timer.rows()` returns a copy of the
`PhaseTiming.Phase` rows in order, each with `name`, `seconds` and `ok`. `timer.total()` adds their seconds,
and `timer.slowest()` returns the first phase with the most seconds, or `nil`.

`timer.summary()` returns `PhaseTiming.format(phases)`: an aligned table with a header, one row per phase and
a total. Each row shows seconds, the share of the total, and `failed` or `slowest` where that applies.
With no phases it returns `no phases timed`. `PhaseTiming.seconds(value)` rounds to one decimal place, as in
`1.2s`, and `PhaseTiming.share(value, total)` rounds to a whole percent, with `0%` when the total is zero.

In the Execute source checkout, see `tools/phase-timing.verify.luau` for the executable specification.

## Ship example

Two runnable examples compose these parts with fakes, so they publish nothing and leave no files.
From an Execute checkout, run `lute run examples/ship.luau` or `lute run examples/release-single-place.luau`.

The [ship example](../../examples/ship.luau) writes a plan, then times build, checks and scenario proof and
records each as a gate. `Promotion.sequence` then moves the commit through two
[publish targets](roblox.md#publish-targets), publishing and [smoke testing](roblox.md#post-publish-smoke)
each one in its stage. Its `admit` returns the plan's problem or an earlier target's smoke refusal.
Each stage runs under `Promotion.supervise` as a real child process: the same file with a `stage` argument, which writes
its heartbeat, publishes through a fake host and records the journal that the parent then reads.
The example is a pattern to adapt, and the adopter still owns commands, thresholds and authority.

The [single-place example](../../examples/release-single-place.luau) follows one place from plan to proof.
It writes the plan and the pending record, calls `PlacePublication.run`, records the outcome in the journal and
marks the release unproven. It then reads a [release verdict](#release-verdicts) and records the probe result,
printing each step's answer.
