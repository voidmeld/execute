# Roblox reference

## Open Cloud

Publishes Roblox places and accesses data stores/assets via Open Cloud with preflight key/destination checks; never logs or returns the API key. Types: `OpenCloud.Metadata`, `OpenCloud.Response`, `OpenCloud.Request`, `OpenCloud.Visibility`, `OpenCloud.CreatorType`, `OpenCloud.Policy`, `OpenCloud.Deps`, `OpenCloud.Destination`, `OpenCloud.PublishResponse`, `OpenCloud.EntryContent`, `OpenCloud.CredentialReceipt`.

| Export | Behavior |
| --- | --- |
| `OpenCloud.API_BASE`, `OpenCloud.PLACE_SCOPE`, `OpenCloud.DECISION`, `OpenCloud.PROOF_SOURCE` | Constants for Open Cloud origin, place scope, and credential receipts. |
| `OpenCloud.exactFields(value, required, optional?) -> boolean` | True for plain table with all `required` fields and no extras outside `optional`. |
| `OpenCloud.decode(response) -> { [string]: unknown }?` | Decodes JSON object from 2xx response, else `nil`. |
| `OpenCloud.expirationMillis(value) -> number?` | Parses UTC timestamp to epoch milliseconds. |
| `OpenCloud.placeScope(key, policy, universeId, now) -> boolean` | True if enabled, unexpired key belongs to operator with one write-only place scope for `universeId`. |
| `OpenCloud.destinationVisibility(universe, policy, universeId) -> string?` | Returns `PRIVATE` or admitted `PUBLIC` for policy-owned universe (`groupId` or `userId`/`creatorType="user"`). |
| `OpenCloud.preflight(deps, policy, universeId) -> (Destination?, string?)` | Checks key and universe; returns destination or `nil` + `preflight_invalid` / `operator_preflight_failed` / `destination_preflight_failed`. |
| `OpenCloud.publish(deps, policy, universeId, placeId, bytes) -> (string, Destination, PublishResponse)` | Runs preflight (throws `policy.contracts.refusal` with `mutationIssued=false` on failure), uploads with 2 retries (5s, 15s) on 429/5xx, throws `policy.contracts.response` on ambiguous response. |
| `OpenCloud.readPlace(deps, universeId, placeId) -> { [string]: unknown }` | Reads a place for `PlacePublication.Host`'s `readPlace` callback, with a 30s request timeout and 2 retries (2s, 5s) on 429/5xx or a thrown request; throws the last reason otherwise. |
| `OpenCloud.entryUrl(universeId, store, entry, scope?) -> string` | Standard data store URL (`scope` defaults to `global`). |
| `OpenCloud.readEntry(apiKey, request, universeId, store, entry, scope?) -> (unknown, string?)` | Reads/decodes entry (e.g. [release verdict](release.md#release-verdicts)); errors: `missing`, `unauthorized`, `request_failed`, `http_<status>`, `malformed`. |
| `OpenCloud.listEntries(apiKey, request, universeId, store, prefix, scope?) -> ({ string }?, string?)` | Lists all matching entry IDs across pages (`too_many` past 10,000). |
| `OpenCloud.writeEntry(apiKey, request, universeId, store, entry, content, scope?) -> string?` | Replaces whole entry (`value`, optional `users`, `attributes`); returns `nil` or reason. |
| `OpenCloud.liveVersion(apiKey, request, placeId) -> (number?, string?)` | Newest published place version (0 if none); needs separate `asset:read` key (`unauthorized:asset:read`, `order_unknown`, `incomplete`). See [what published proves](#what-published-proves). |
| `OpenCloud.assetScope(introspection, requirement, operators) -> (CredentialReceipt?, string)` | Validates group-only asset key (`upload_asset`/`grant_asset_universe_use`, 32+ hex nonce, commit). |
| `OpenCloud.introspectAssetScope(apiKey, request, requirement, operators) -> (CredentialReceipt?, string)` | Introspects key then runs `assetScope`. |

## Rojo endpoint

Pins Studio's Rojo plugin settings (`settings.json`) to a project's `name`, `servePort`, and `servePlaceIds` with auto-reconnect and confirmation (`Unlisted PlaceId` unless already `Never`). Types: `RojoEndpoint.Project`, `RojoEndpoint.Io`. `pinFile(settingsPath, projectPath, io)` returns `(boolean, reason?)` without writing on `project_unreadable`, `project_invalid`, `project_name_missing`, `serve_port_missing`, `serve_place_ids_missing`, `serve_place_id_invalid`, or `settings_invalid`.

On macOS, authorize the cloud target first, then pass its positive decimal ID strings to `RojoEndpoint.macEditPlace(placeId, universeId)`.
It returns no command and `place_id_invalid` or `universe_id_invalid` for malformed IDs.
Run the returned argument list through your host after pinning the endpoint.
It uses `/usr/bin/open` with the Studio EditPlace URL so Studio loads the Rojo plugin.
`RojoEndpoint.studioPlace(command)` reads `placeId` and `universeId` back from a Studio process command line, whether it carries this URL in `-protocolString` or plain `--placeId` flags. It returns `nil` for other programs.
Verify the opened place, universe and Rojo connection before editing. A successful handoff alone does not prove sync.

## Place publication evidence

Pure validators (`extensions/roblox/place-evidence`) binding receipts to version and destination: `version`, `matchesResponse`, `readback`, `exactKeys`, `path`, `url`.

## Issue one journaled place publication

`PlacePublication.run(request, host) -> (status, reason, fields, version?)` (`extensions/roblox/place-publication`) checks destination before upload and records response + final readback. Persist returned fields even on ambiguous/hold outcomes.

## Publish several places as one transaction

`extensions/roblox/place-transaction` retains artifact bytes first, then uploads and proves places in order; safe to rerun after crash/refusal.

| Export | Behavior |
| --- | --- |
| `PlaceTransaction.new(contract, store, digest, liveVersion)` | Returns `{ prepare, run, state, retention }`. `store` writes atomically (`OpsFiles.writeFile`). |
| `prepare(plan, reader?) -> string?` | Reads live versions, verifies [release candidate](release.md#release-candidates) via `reader`, retains bytes, marks transaction current. |
| `run(id, host, replaces?) -> Outcome` | Uploads remaining places from retained bytes and proves live versions. |
| `state(id) -> State` | Journal-only status (`missing`, `prepared`, `partial`, `uncertain`, `uploaded`, `complete`). |
| `retention(place) -> Target` | Target for [journal retention](release.md#journal-retention) with `PlaceTransaction.identify`. |

Types: `PlaceTransaction.Contract`, `PlaceTransaction.Plan`, `PlaceTransaction.Place`, `PlaceTransaction.LiveVersion`, `PlaceTransaction.Host`, `PlaceTransaction.Outcome`, `PlaceTransaction.State`, `PlaceTransaction.PlaceState`, `PlaceTransaction.Status`, `PlaceTransaction.PlaceStatus`.

### What `published` proves

`run` returns `published` only when upload answers and post-upload `liveVersion` reads agree for every place. Reasons: `live_version_unreadable:<why>`, `unconfirmed:<why>` (rerun safely), `live_version_behind:<n>` (wait for list catch-up), `publish_claim_slow` (>1s claim write; rerun), `place_changed:<version>`.

### Versions from someone else

Uploads require live version to match last accounted version; external edits yield `place_changed:<version>` (override one version via `replaces = { [name] = version }`). Re-preparing an earlier commit uses a new `id`; superseded runs return `transaction_superseded:<id>`.

### Late uploads, locks and shared directories

Enforces `settleSeconds` (default 120) plus `uploadSeconds` after crashes before retrying (`publish_unsettled:<seconds>s`). `lock` guards the directory; give `publish` its own timeout rather than wrapping `run` in [`Promotion.bounded`](modules.md#toolslibpromotionluau). Shared directories isolate places by transaction name (`place_owned_by_transaction:<name>`).

## Read retained place receipts

`PlaceReceipt.decode(bytes, contract) -> (row?, problem?)` (`extensions/roblox/place-receipt`) validates destination, status, required fields, and caller `validate(row, allowed)`. Returns `nil, nil` when missing or `nil, "receipt_invalid"` on malformed data.

## Bind prepared place inputs

`PlaceEvidence.prepared(paths, bytes, hash)` computes digests/size for `buildOutput`, `projectFile`, `identityFile`; `PlaceEvidence.matchesPrepared(raw, paths, isDigest)` validates the stored shape.

## Publish targets

`extensions/roblox/publish-targets` manages a multi-place matrix. Types: `PublishTargets.Row`, `PublishTargets.Target`, `PublishTargets.CommandResult`, `PublishTargets.Build`, `PublishTargets.Publication`.

- `PublishTargets.matrix(rows)` validates names, positive IDs, unique places/outputs, non-`-` paths (default output `build/<name>.rbxl`). Errors: `publish_targets_empty`, `publish_target_{name,universe,place,project,output}_{invalid,duplicate,missing}:<name|index>`.
- `PublishTargets.select(targets, names)` filters in matrix order (`publish_target_unknown:<name>`).
- `PublishTargets.buildCommand(target)` returns `{ "rojo", "build", project, "--output", output }`; `PublishTargets.build(targets, run)` builds all (`built <output>`, `build_exit_<code>:<line>`, `build_threw:<err>`).
- `PublishTargets.each(targets, publish)` runs [journaled publication](#issue-one-journaled-place-publication) in order, marking remaining `SKIPPED` (`publish_target_not_attempted`) after first non-`PUBLISHED` and throws as `AMBIGUOUS` (`publish_target_threw:<err>`). `PublishTargets.settled(rows)` returns first non-`PUBLISHED` row or `nil`.

## Post-publish smoke

`extensions/roblox/publish-smoke` probes published places and records [release outcomes](release.md#release-outcomes). Types: `PublishSmoke.Probe`, `PublishSmoke.Reading`, `PublishSmoke.Host`, `PublishSmoke.Outcome`.

- `PublishSmoke.run(target, version, probe, host)` returns `pass`/`slow` (via `ReleaseOutcome.classify`), `refused` (`publish_smoke_refused` / `publish_smoke_probe_threw:<err>`), or `unproven` (`publish_smoke_timed_out:<n>s` / `publish_smoke_value_invalid`). Probe enforces its own deadline.
- `PublishSmoke.release(target, version)` builds `<target>@<version>`. `PublishSmoke.all(targets, versions, probe, host)` probes each target.
- `PublishSmoke.record(bytes, outcome)` writes via `ReleaseOutcome.record`; `PublishSmoke.refusal(bytes, targets, limit, reason)` checks each target's rows and returns first refusal or `nil`.
