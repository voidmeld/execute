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

This module exports the types `OpenCloud.Metadata`, `OpenCloud.Response`, `OpenCloud.Request`, `OpenCloud.Visibility`, `OpenCloud.CreatorType`, `OpenCloud.Policy`, `OpenCloud.Deps`, `OpenCloud.Destination`, `OpenCloud.PublishResponse`, and `OpenCloud.CredentialReceipt`.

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
