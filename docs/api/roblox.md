# Roblox reference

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
[release verdict](release.md#release-verdicts). `readEntry` reads one entry with a key that has data store read
access. It decodes an entry whose value is a JSON string. It returns `nil` and `missing`, `unauthorized`,
`http_<status>`, `malformed` or `request_failed` instead of a value when the read does not succeed.

In the Execute source checkout, see `extensions/roblox/open-cloud.verify.luau` for the executable specification.

This module exports the types `OpenCloud.Metadata`, `OpenCloud.Response`, `OpenCloud.Request`, `OpenCloud.Visibility`, `OpenCloud.CreatorType`, `OpenCloud.Policy`, `OpenCloud.Deps`, `OpenCloud.Destination`, `OpenCloud.PublishResponse`, `OpenCloud.EntryContent`, and `OpenCloud.CredentialReceipt`.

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

`entryUrl(universeId: string, store: string, entry: string, scope: string?) -> string`

`entryUrl` returns the standard data store entry URL with each segment percent-encoded. Without a `scope`, the URL means the `global` scope.

### `OpenCloud.readEntry`

`readEntry(apiKey: string, request: Request, universeId: string, store: string, entry: string, scope: string?) -> (unknown, string?)`

`readEntry` returns the entry's value, or `nil` and one of `missing`, `unauthorized`, `request_failed`, `http_<status>` and `malformed`. The two functions below use the same reasons.

### `OpenCloud.listEntries`

`listEntries(apiKey: string, request: Request, universeId: string, store: string, prefix: string, scope: string?) -> ({ string }?, string?)`

`listEntries` returns the id of every entry that starts with `prefix`, across all pages. It never returns part of a list: a page that fails gives its reason, and more than 10,000 entries give `too_many`.

### `OpenCloud.writeEntry`

`writeEntry(apiKey: string, request: Request, universeId: string, store: string, entry: string, content: EntryContent, scope: string?) -> string?`

`writeEntry` creates or replaces an entry and returns nil, or the reason. The write replaces the whole entry, so `content` holds `value` and the optional `users` and `attributes`, and the platform clears the ones you leave out. After `request_failed` the write may still have arrived. Writing the same content again is safe.

### `OpenCloud.liveVersion`

`liveVersion(apiKey: string, request: Request, placeId: string) -> (number?, string?)`

`liveVersion` returns the newest published version of a place, or 0 when none is published. It needs a key with the `asset:read` scope. The place key for `preflight` cannot also carry that scope, so use a second key. Without the scope it returns `nil` and `unauthorized:asset:read`, `order_unknown` if the platform stops listing the newest version first, and `incomplete` when the first page holds no published version but more pages follow. [What was checked](#what-published-proves) against the live service is listed with the transaction.

### `OpenCloud.assetScope`

`assetScope(introspection: unknown, requirement: unknown, operators: { [number]: string }) -> (CredentialReceipt?, string)`

`assetScope` returns a receipt that names the operator from `operators`, or `nil` and the first reason.

### `OpenCloud.introspectAssetScope`

`introspectAssetScope(apiKey: string, request: Request, requirement: unknown, operators: { [number]: string }) -> (CredentialReceipt?, string)`

`introspectAssetScope` introspects the key with `request` and then applies `assetScope`.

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

## Place publication evidence

Use the place evidence module when binding a publication receipt to a version and destination.
Supply your own authenticated place reader and expected root flag.

```luau
local Place = require("@execute/extensions/roblox/place-evidence")
local version = assert(Place.version(receipt.placeVersionId))
assert(Place.matchesResponse(receipt.publishResponse, version))
local observed, reason = Place.readback(readPlace, key, universeId, placeId, expectedRoot)
assert(observed, reason)
```

## Issue one journaled place publication

After recording write-ahead intent, call the single-attempt operation with an authenticated reader, sender and destination policy. It checks the destination before calling the sender and records the response and final readback. Persist the returned fields even after an uncertain response or a lost final read. The caller owns authorization, retry decisions and the journal.

```luau
local Publication = require("@execute/extensions/roblox/place-publication")
local status, reason, fields, version = Publication.run(request, host)
recordDisposition(status, reason, fields, version)
```

## Publish several places as one transaction

Use a place transaction when one release uploads more than one place, or when a crash must never leave you guessing.
It retains the exact bytes first, then uploads and records each place in order. Run the same call again after a
crash or a refusal: it keeps every place that its records prove and continues with the rest.

```luau
local PlaceTransaction = require("@execute/extensions/roblox/place-transaction")
local transaction = PlaceTransaction.new(
	{ name = "production", directory = "ops/publish", uploadSeconds = 300 }, store, sha256,
	function(placeId)
		return OpenCloud.liveVersion(assetReadKey, request, placeId)
	end
)
local problem = transaction.prepare({
	id = commit, commit = commit, candidate = candidate,
	places = { { name = "lobby", universeId = "1", placeId = "2", root = true, artifact = bytes } },
}, candidateReader)
assert(problem == nil, problem)
local outcome = transaction.run(commit, {
	key = placeKey, now = os.time, place = publicationHost,
	lock = function(work)
		return LandLock.with(root .. "/ops/publish.lock", "release", work)
	end,
})
assert(outcome.ok, outcome.reason)
```

| Function | What it does |
| --- | --- |
| `PlaceTransaction.new(contract, store, digest, liveVersion)` | Returns the four functions below. `store` is a `ReleaseJournal.Store`, whose `write` must replace a file atomically, as `OpsFiles.writeFile` does. |
| `prepare(plan, reader?) -> string?` | Reads the live version of every place, then retains each artifact and makes this the current transaction. Returns nil, or a reason with nothing uploaded. |
| `run(id, host, replaces?) -> Outcome` | Uploads what is left from the retained bytes, then proves every place. `versions` holds each known version. On a stop, `reason` and usually `place` say why. |
| `state(id) -> State` | Reads the journal only. Returns the status of the transaction and of each place. |
| `retention(place) -> Target` | Returns a target for [journal retention](release.md#journal-retention). Pass `PlaceTransaction.identify` as the policy's `identify`. |

A plan with a [release candidate](release.md#release-candidates) needs its `reader`. The first `prepare` checks that the candidate has the plan's commit, holds every artifact and still matches the checkout. Later calls use only the retained bytes.

### What `published` proves

The platform gives two facts. The answer to an upload names the version that it created, and the list of versions shows which one is live.
`run` returns `published` only when both name the same version for every place, read after the last upload. A repeated run reads the live versions again, so an old success never answers for today.
Nothing on the platform reports the bytes of a live version. That a version holds the uploaded bytes rests on the answer to the upload.

The version read was checked against the live service, read only, on real places. Every list came newest first, and the newest number was the live version wherever that was known from another source. A key without `asset:read` got status 403.
Two cases were not checked: a place that has never been published, and a list longer than one page. `liveVersion` reads one page of 50 versions, and gives a reason when that page cannot settle the answer.

| `reason` | What to do |
| --- | --- |
| `live_version_unreadable:<why>` | Nothing was uploaded to this place. `unauthorized:asset:read` means that the key lacks the `asset:read` scope. |
| `unconfirmed:<why>` | The place was uploaded, but its live version could not be read or the list does not show it yet. Run again: it reads and uploads nothing twice. |
| `live_version_behind:<n>` | The newest version in the list is `n`, older than one that this transaction got as an answer. After an upload it follows `unconfirmed:`. Nothing is uploaded until the list catches up, so run again later. If the list never shows the answered version, only a newer version that you publish by hand ends this. Then handle it as `place_changed`. |
| `publish_claim_slow` | Recording the claim on the place took longer than one second, a fixed limit, so nothing was sent. Run again: it starts the upload afresh. |
| `place_changed:<version>` | The live version is not one that this transaction uploaded. Look at it, then decide as described below. |

### Versions from someone else

An upload starts only when the live version is the last one that this transaction accounted for. Everything else is `place_changed:<version>`: a save from Studio, a place that had versions before its first transaction, or an upload that arrived without an answer.
To replace that version, name it: `run(id, host, { lobby = 12 })`. The permission covers that one version, so a later change stops the run again. The same call uploads the place again when a finished transaction was overwritten.
To go back to an earlier commit, prepare it again under a new `id`. Its old one answers `transaction_superseded:<id>`, because a transaction that a newer one replaced never becomes current again.

The platform has no upload that is conditional on the live version. A version that someone saves between the last read and the upload is replaced without a warning, but it stays in the place's history.

### Late uploads, locks and shared directories

An upload can still arrive after its caller gave up. So no upload starts on a place until `settleSeconds`, 120 by default, have passed since the previous upload to it ended, whichever transaction sent it.
After a crash the end is unknown, and the wait also includes `uploadSeconds`, the longest time that one `publish` call can take with its retries. A run returns `publish_unsettled:<seconds>s` during the wait.
The journal records that wait right before it sends the upload.
Then it uploads a place again if its last upload has no proven answer and nothing arrived. The platform promises no limit for a late upload. One that arrives even later shows as `place_changed`.

`lock` must hold one lock for the whole directory while it calls `work`. If you stop waiting for `run` from outside, for example with [`Promotion.bounded`](modules.md#toolslibpromotionluau), the lock stays held until the process ends. Give `publish` its own time limit instead.
A `prepare` needs no lock. It makes the new transaction current at once, so an older run stops before its next upload with `transaction_superseded:<id>`.

Several transactions can share a directory, because every record carries the transaction's name. A place belongs to the first transaction that uploads it, and any other gets `place_owned_by_transaction:<name>`.
A damaged record, one of another tool, or one that names another place or other bytes throws an error that names its file.

| `State.status` | What the journal proves |
| --- | --- |
| `missing` | The plan was not recorded and nothing was uploaded. Prepare it again. |
| `prepared` | Every artifact is retained and no upload is known to have started. |
| `partial` | Some places have an answered upload, and no upload is in doubt. |
| `uncertain` | An upload was sent and has no proven answer. |
| `uploaded` | Every upload was answered, but the live versions are not proven yet. |
| `complete` | Everything was proven once. Only `run` knows whether it is still live. |

`PlaceTransaction.Contract` is `{ name, directory, uploadSeconds, settleSeconds? }`. `PlaceTransaction.Plan` is `{ id, commit, places, candidate? }`. Each `PlaceTransaction.Place` is `{ name, universeId, placeId, root, artifact }`.
`PlaceTransaction.LiveVersion` is `(placeId) -> (number?, string?)`: the live version, 0 when there is none, or nil and a reason.
`PlaceTransaction.Host` supplies `key(place)`, `now()` in epoch seconds, `lock(work)`, an optional `log`, and `place` as the host of [one publication](#issue-one-journaled-place-publication).
`PlaceTransaction.Outcome` is `{ ok, reason, place?, versions }`. `PlaceTransaction.State` is `{ status, current, places }`, and each `PlaceTransaction.PlaceState` is `{ name, status, attempt, version? }`.
`PlaceTransaction.Status` and `PlaceTransaction.PlaceStatus` name the two status sets.

In the Execute source checkout, `extensions/roblox/place-transaction.verify.luau` simulates competing releases with slow and late uploads, hand edits, failed reads, crashes and restarts, and compares each report with what is live.

## Read retained place receipts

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

## Bind prepared place inputs

```luau
local paths = { buildOutput = outputPath, projectFile = projectPath, identityFile = identityPath }
local attempt = PlaceEvidence.prepared(paths, preparedBytes, sha256)
assert(PlaceEvidence.matchesPrepared(attempt, paths, isSha256))
```

Supply `artifact`, `projectBytes` and `identityBytes` from the prepared checkout. The journal can retain the returned paths, digests and artifact size. The reader validates the stored shape and destination paths. Comparing the recorded digests to fresh bytes remains the caller's responsibility.

## Publish targets

Declare every place a product publishes in one matrix, then build and publish them by name.
`PublishTargets.matrix(rows)` takes `PublishTargets.Row` values: a `name`, the `universeId` and `placeId` as
decimal strings, the Rojo `project` file and an optional `output`. A missing output becomes
`build/<name>.rbxl`. It returns `PublishTargets.Target` values in declared order, or `nil` and one of:

- `publish_targets_empty`
- `publish_target_name_invalid:<index>` for a name that is not letters, digits, `_` or `-`, or
  `publish_target_name_duplicate:<name>`
- `publish_target_universe_invalid:<name>` or `publish_target_place_invalid:<name>` for an id that is not a
  positive decimal string
- `publish_target_place_duplicate:<name>` when two rows name the same universe and place
- `publish_target_project_missing:<name>`, `publish_target_output_missing:<name>` or
  `publish_target_output_duplicate:<name>`
- `publish_target_project_invalid:<name>` or `publish_target_output_invalid:<name>` for a path that starts with
  `-`, which the build command would read as a flag

```luau
local PublishTargets = require("@execute/extensions/roblox/publish-targets")
local targets = assert(PublishTargets.matrix({
	{ name = "staging", universeId = "1001", placeId = "2001", project = "default.project.json" },
	{ name = "production", universeId = "1002", placeId = "2002", project = "default.project.json" },
}))
local builds = PublishTargets.build(targets, run)
local rows = PublishTargets.each(assert(PublishTargets.select(targets, { "staging" })), publishOne)
local unsettled = PublishTargets.settled(rows)
```

`PublishTargets.select(targets, names)` returns the named targets in matrix order, or `nil` and
`publish_target_unknown:<name>`, or `publish_targets_empty` when no name is given.
`PublishTargets.buildCommand(target)` returns `rojo build <project> --output <output>` as an argument list.
`PublishTargets.build(targets, run)` passes each command to your `run`, which returns a
`PublishTargets.CommandResult` with `exitcode`, `stdout`, `stderr` and the optional `signal` and `timedOut`. It builds every target and returns one
`PublishTargets.Build` each, with `ok` and a `detail`: `built <output>`, `build_exit_<code>:<last output line>`
or `build_threw:<error>`.

`PublishTargets.each(targets, publish)` calls your `publish(target)` in order and returns one
`PublishTargets.Publication` per target with the `status`, `reason` and optional `version` it returned.
Wrap [one journaled publication](#issue-one-journaled-place-publication) in that function. After the first
status other than `PUBLISHED` it attempts no later target and reports each as `SKIPPED` with
`publish_target_not_attempted`. A `publish` that raises is reported as `AMBIGUOUS` with
`publish_target_threw:<error>`, because the upload may have landed.
`PublishTargets.settled(rows)` returns the first row that is not `PUBLISHED`. It returns `nil` when every row is
`PUBLISHED`, and also for an empty list, so pass it the rows of a non-empty matrix.
Authorization, the key, each target's journal and every retry decision stay with the caller.

In the Execute source checkout, see `extensions/roblox/publish-targets.verify.luau` for the executable specification.

## Post-publish smoke

After a place is published, run the product's own probe against it and record what a user would meet.
`PublishSmoke.run(target, version, probe, host)` calls a `PublishSmoke.Probe`, your function that takes the
target and version and returns a `PublishSmoke.Reading`. A reading has `ok`, an optional measured `value`
such as seconds until a user can act, and an optional `detail`. The `PublishSmoke.Host` supplies your `clock`
in seconds, an optional `slowAfter` threshold and an optional `timeoutSeconds`.

```luau
local PublishSmoke = require("@execute/extensions/roblox/publish-smoke")
local outcome = PublishSmoke.run(target, version, joinAndMeasure, { clock = os.clock, slowAfter = 20 })
ledger = PublishSmoke.record(ledger, outcome)
local held = PublishSmoke.refusal(ledger, { target.name }, unprovenLimit, reason)
```

It returns a `PublishSmoke.Outcome` with the `target` name, `version`, `release` key, `result`, `value`,
`detail` and the `seconds` the probe took. The result uses the [release outcome](release.md#release-outcomes) words:

- `pass` or `slow` for an `ok` reading, chosen by `ReleaseOutcome.classify` against `slowAfter`; with no
  threshold it is `pass`, and with no value the elapsed seconds are the value
- `refused` when the reading is not `ok`, with its detail or `publish_smoke_refused`, and when the probe raises,
  with `publish_smoke_probe_threw:<error>`
- `unproven` with `publish_smoke_timed_out:<seconds>s` when `timeoutSeconds` passed before the probe returned `ok`, or
  with `publish_smoke_value_invalid` for a negative or non-finite value

`timeoutSeconds` is judged after the probe returns. The helper cannot interrupt a probe, so the probe must enforce its own deadline.
`PublishSmoke.release(target, version)` returns the key `<target>@<version>` and raises when either part
contains a space or the target contains `@`. `PublishSmoke.all(targets, versions, probe, host)` probes each
target at the version mapped to its name and raises when a target has none.

`PublishSmoke.record(bytes, outcome)` returns the next release outcome bytes with that key's result, through
`ReleaseOutcome.record`. Record `unproven` under the same key when the place is published.
One record then holds every target, so `ReleaseOutcome.refusal` on it reads only the latest rows of all targets.
`PublishSmoke.refusal(bytes, targets, limit, reason)` applies the same rule to each named target's own rows
and returns the first `release_outcome_unproven:<count>` or `release_outcome_refused:<release>`, or `nil`.
The limit, the thresholds and what the probe does stay with the product.

In the Execute source checkout, see `extensions/roblox/publish-smoke.verify.luau` for the executable specification.
