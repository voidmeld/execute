--!strict
local json = require("@std/json")
local Evidence = require("./place-evidence")
local Journal = require("../../tools/lib/release-journal")
local Publication = require("./place-publication")
local Receipt = require("./place-receipt")

export type Publish = (string, string, string, string) -> (string, unknown, unknown)
export type Target = { name: string, universeId: string, placeId: string, root: boolean, paths: Evidence.PreparedPaths }
export type Policy = {
	contract: string,
	target: Target,
	receipt: string,
	extension: string,
	digest: (string) -> string,
	preflightRefusal: (unknown) -> string?,
	validDestination: (unknown, string) -> boolean,
	describeFailure: (unknown) -> string,
	validIdentity: (input: Input) -> boolean,
	fields: { [string]: json.Value }?,
	validate: ((receipt: json.Object, allowed: { [string]: boolean }) -> boolean)?,
}
export type Host = {
	read: (path: string) -> string?,
	write: (path: string, bytes: string) -> (),
	modified: (path: string) -> number?,
	key: () -> string?,
	readPlace: (string, string, string) -> unknown,
	publish: Publish,
}
export type Input = { commit: string, artifact: string, projectBytes: string, identityBytes: string }
export type Outcome = {
	published: boolean,
	reason: string,
	detail: string?,
	version: string?,
	receipt: json.Object?,
	reconcile: boolean?,
}

local AWAITING = "PUBLISHED_AWAITING_PLAYER"
local UNPUBLISHED = "reconciled_unpublished"
local UNKNOWN_VERSION = "reconciled_published_unknown_version"
local ATTEMPTS = table.freeze({ "refused", "ambiguous", "hold", "published-awaiting-player", "verified" })
local PreparedPublish = {}

local function isCommit(value: unknown): boolean
	return type(value) == "string" and (#value == 40 or #value == 64) and value:match("^[0-9a-f]+$") ~= nil
end

local function isDigest(value: unknown): boolean
	return type(value) == "string" and #value == 64 and value:match("^[0-9a-f]+$") ~= nil
end

local function refusal(reason: string, detail: string?): Outcome
	return { published = false, reason = reason, detail = detail }
end

local function pendingSuffix(retryOf: json.Value): string
	return if type(retryOf) == "string" then "pending-" .. retryOf else "pending"
end

local function retryUnpublished(receipt: json.Object): boolean
	return receipt.status == "HOLD" and receipt.reason == UNPUBLISHED and receipt.placeVersionId == nil
end

function PreparedPublish.decode(policy: Policy, bytes: string?): (json.Object?, string?)
	return Receipt.decode(bytes, {
		name = policy.contract,
		target = policy.target.name,
		universeId = policy.target.universeId,
		placeId = policy.target.placeId,
		validate = function(receipt, allowed)
			for name in policy.fields or {} do
				allowed[name] = true
			end
			allowed.retryOf = isDigest(receipt.retryOf)
			allowed.reconciliation = receipt.status == "HOLD"
				and (receipt.reason == UNPUBLISHED or receipt.reason == UNKNOWN_VERSION)
				and type(receipt.reconciliation) == "table"
			return isCommit(receipt.commit)
				and Evidence.matchesPrepared(receipt.attempt, policy.target.paths, isDigest)
				and (policy.validate == nil or policy.validate(receipt, allowed))
		end,
	})
end

function PreparedPublish.version(policy: Policy, receipt: json.Object): string?
	local version = Evidence.version(receipt.placeVersionId)
	local readback = json.asObject(receipt.readback)
	local place = if readback then json.asObject(readback.place) else nil
	if
		version == nil
		or place == nil
		or place.path ~= Evidence.path(policy.target.universeId, policy.target.placeId)
		or place.root ~= policy.target.root
		or not Evidence.matchesResponse(receipt.publishResponse, version)
		or not policy.validDestination(receipt.openCloudPreflight, policy.target.universeId)
	then
		return nil
	end
	return version
end

local function value(raw: unknown): json.Value
	if type(raw) == "string" or type(raw) == "number" or type(raw) == "boolean" then
		return raw
	elseif type(raw) ~= "table" then
		return nil
	end
	local items: { json.Value } = {}
	local fields: { [string]: json.Value } = {}
	for key, entry in raw do
		if type(key) == "string" then
			fields[key] = value(entry)
		elseif type(key) == "number" then
			items[key] = value(entry)
		end
	end
	return if #items > 0 then items else json.object(fields)
end

local function prepared(policy: Policy, host: Host, input: Input): (json.Object?, string?)
	local paths = policy.target.paths
	if not isCommit(input.commit) or not policy.validIdentity(input) then
		return nil, "source_identity_invalid"
	elseif input.artifact == "" or input.projectBytes == "" or input.identityBytes == "" then
		return nil, "prepared_bytes_missing"
	elseif
		host.read(paths.buildOutput) ~= input.artifact
		or host.read(paths.projectFile) ~= input.projectBytes
		or host.read(paths.identityFile) ~= input.identityBytes
	then
		return nil, "prepared_bytes_changed"
	end
	return json.asObject(value(Evidence.prepared(paths, input, policy.digest))), nil
end

local function bound(policy: Policy, host: Host, prior: json.Object, bytes: string): boolean
	local commit, status = prior.commit, prior.status
	assert(type(commit) == "string" and type(status) == "string")
	local suffix = if status == "PENDING" then pendingSuffix(prior.retryOf) else Journal.statusSuffix(status)
	return host.read(Journal.attemptPath(policy.receipt, commit, suffix)) == bytes
		or host.read(Journal.observationPath(policy.receipt, commit, status, bytes, policy.digest)) == bytes
end

local function inspect(policy: Policy, host: Host, input: Input): (Outcome, json.Object?, json.Object?, string?)
	local attempt, problem = prepared(policy, host, input)
	if attempt == nil then
		return refusal(assert(problem), policy.target.name), nil, nil, nil
	end
	local ready: Outcome = { published = false, reason = "prepared" }
	local bytes = host.read(policy.receipt)
	local prior, invalid = PreparedPublish.decode(policy, bytes)
	if invalid then
		return refusal(invalid, policy.receipt), nil, nil, nil
	end
	local place = policy.target.name .. "@" .. input.commit
	local refusedBefore, unpublished = false, false
	if prior ~= nil and bytes ~= nil then
		local status = prior.status
		local sameCommit = prior.commit == input.commit
		local before = assert(json.asObject(prior.attempt))
		if not bound(policy, host, prior, bytes) then
			return refusal("receipt_invalid", policy.receipt .. ":immutable_binding"), nil, nil, nil
		elseif prior.reason == UNKNOWN_VERSION then
			return refusal("published_unknown_version", policy.receipt), nil, nil, nil
		elseif status == "PENDING" or status == "AMBIGUOUS" then
			local held = refusal("retry_refused", policy.target.name .. "@" .. tostring(prior.commit))
			held.reconcile = status == "AMBIGUOUS" and prior.placeVersionId == nil
			return held, nil, nil, nil
		end
		refusedBefore = sameCommit and status == "REFUSED"
		unpublished = sameCommit and retryUnpublished(prior)
		local landed = sameCommit and (status == AWAITING or status == "VERIFIED")
		if landed or refusedBefore or unpublished then
			for name, value in attempt do
				if type(name) == "string" and before[name] ~= value then
					return refusal("artifact_binding_conflict", policy.target.name .. ":" .. name), nil, nil, nil
				end
			end
		end
		if landed then
			local version = PreparedPublish.version(policy, prior)
			if version == nil then
				return refusal("receipt_invalid", policy.receipt .. ":publication_evidence"), nil, nil, nil
			end
			return { published = true, reason = "published", version = version, receipt = prior }, nil, nil, nil
		elseif not refusedBefore and not unpublished then
			if sameCommit then
				return refusal("unchanged_commit", place), nil, nil, nil
			elseif
				status ~= "REFUSED"
				and not retryUnpublished(prior)
				and before.artifactSha256 == attempt.artifactSha256
			then
				return refusal("unchanged_artifact", place), nil, nil, nil
			end
		end
	end
	local reconciled = unpublished or (refusedBefore and prior ~= nil and prior.retryOf ~= nil)
	if prior == nil and host.read(Journal.attemptPath(policy.receipt, input.commit, "pending")) ~= nil then
		return refusal("retry_refused", place), nil, nil, nil
	end
	for _, suffix in ATTEMPTS do
		local retryable = ((refusedBefore or unpublished) and suffix == "refused")
			or (reconciled and (suffix == "ambiguous" or suffix == "hold"))
		if not retryable and host.read(Journal.attemptPath(policy.receipt, input.commit, suffix)) ~= nil then
			return refusal("retry_refused", place), nil, nil, nil
		end
	end
	local retryOf: string? = nil
	if prior ~= nil and bytes ~= nil and unpublished then
		retryOf = policy.digest(bytes)
	elseif prior ~= nil and refusedBefore and type(prior.retryOf) == "string" then
		retryOf = prior.retryOf
	end
	return ready, attempt, prior, retryOf
end

function PreparedPublish.check(policy: Policy, host: Host, input: Input): Outcome
	return (inspect(policy, host, input))
end

local function retainArtifact(policy: Policy, journal: Journal.Store, input: Input): string?
	local path = Journal.payloadPath(policy.receipt, input.commit, policy.extension)
	local existing = journal.read(path)
	if existing ~= nil then
		return if existing == input.artifact then nil else "artifact_binding_conflict"
	end
	return if Journal.write(journal, path, input.artifact) then "artifact_write_failed" else nil
end

local function bank(policy: Policy, journal: Journal.Store, receipt: json.Object, observation: boolean): string?
	local commit, status = receipt.commit, receipt.status
	assert(type(commit) == "string" and type(status) == "string")
	local _, problem =
		Journal.record(journal, policy.receipt, commit, status, json.serialize(receipt), observation, policy.digest)
	return problem
end

function PreparedPublish.run(policy: Policy, host: Host, input: Input): Outcome
	local checked, attempt, _, retryOf = inspect(policy, host, input)
	if attempt == nil then
		return checked
	end
	local target = policy.target
	local key = host.key()
	if key == nil or key == "" then
		return refusal("credential_missing", target.placeId)
	end
	local journal: Journal.Store = { read = host.read, write = host.write }
	local unretained = retainArtifact(policy, journal, input)
	if unretained then
		return refusal(unretained, target.name)
	end
	local pending: { [string]: json.Value } = {}
	for name, entry in policy.fields or {} do
		pending[name] = entry
	end
	pending.contract = policy.contract
	pending.status = "PENDING"
	pending.target = target.name
	pending.commit = input.commit
	pending.universeId = target.universeId
	pending.placeId = target.placeId
	pending.attempt = attempt
	pending.retryOf = retryOf
	local path = Journal.attemptPath(policy.receipt, input.commit, pendingSuffix(retryOf))
	local unwritten = Journal.writeOnceDocument(journal, path, json.serialize(pending))
	if unwritten == nil then
		unwritten = Journal.write(journal, policy.receipt, assert(host.read(path)))
	end
	if unwritten then
		return refusal(unwritten, path)
	end
	local status, reason, facts, version = Publication.run({
		key = key,
		universeId = target.universeId,
		placeId = target.placeId,
		root = target.root,
		artifact = input.artifact,
	}, {
		readPlace = host.readPlace,
		publish = host.publish,
		preflightRefusal = policy.preflightRefusal,
		validDestination = policy.validDestination,
		describeFailure = policy.describeFailure,
	})
	local published = status == "PUBLISHED"
	local receipt = table.clone(pending)
	for name, fact in facts do
		receipt[name] = value(fact)
	end
	receipt.status = if published then AWAITING else status
	receipt.reason = reason
	local repeated = not published and (retryOf ~= nil or status == "REFUSED")
	local unbanked = bank(policy, journal, receipt, repeated)
	if unbanked then
		return refusal("disposition_write_failed", unbanked)
	end
	return {
		published = published,
		reason = reason,
		detail = if published then nil else target.placeId,
		version = version,
		receipt = receipt,
		reconcile = status == "AMBIGUOUS" and version == nil,
	}
end

function PreparedPublish.reconcile(policy: Policy, host: Host): Outcome
	local bytes = host.read(policy.receipt)
	local prior, invalid = PreparedPublish.decode(policy, bytes)
	if prior == nil or bytes == nil or not bound(policy, host, prior, bytes) then
		return refusal(invalid or "receipt_invalid", policy.receipt)
	end
	local commit, status = prior.commit, prior.status
	if status ~= "PENDING" and status ~= "AMBIGUOUS" then
		return refusal("reconciliation_not_held", policy.receipt)
	elseif prior.placeVersionId ~= nil then
		return refusal("reconciliation_version_known", tostring(prior.placeVersionId))
	end
	assert(type(commit) == "string")
	local source = Journal.attemptPath(policy.receipt, commit, pendingSuffix(prior.retryOf))
	local attemptedAt = host.modified(source)
	if attemptedAt == nil then
		return refusal("attempt_time_unavailable", source)
	end
	local key = host.key()
	if key == nil or key == "" then
		return refusal("credential_missing", policy.target.placeId)
	end
	local target = policy.target
	local place, unread = Evidence.readback(host.readPlace, key, target.universeId, target.placeId, target.root)
	if place == nil then
		return refusal(unread or "readback_unavailable", policy.receipt)
	end
	local landed, updatedAt = Journal.landedSince(attemptedAt, place.updateTime)
	if landed == nil or updatedAt == nil then
		return refusal("readback_update_time_invalid", policy.receipt)
	end
	local receipt = table.clone(prior)
	receipt.status = "HOLD"
	local reason = if landed then UNKNOWN_VERSION else UNPUBLISHED
	receipt.reason = reason
	receipt.readback = json.object({ endpoint = Evidence.url(target.universeId, target.placeId), place = place })
	receipt.reconciliation = json.object({
		attemptedAtEpoch = math.floor(attemptedAt),
		attemptSource = source,
		observedUpdateTime = place.updateTime,
		observedUpdateEpoch = updatedAt,
		placeChangedSinceAttempt = landed,
	})
	local unbanked = bank(policy, { read = host.read, write = host.write }, receipt, true)
	if unbanked then
		return refusal("disposition_write_failed", unbanked)
	end
	return { published = false, reason = reason, receipt = receipt, reconcile = false }
end

function PreparedPublish.retrying(
	publish: Publish,
	preflightRefusal: (unknown) -> string?,
	wait: (seconds: number) -> (),
	delays: { number }
): Publish
	return function(key: string, universeId: string, placeId: string, artifact: string): (string, unknown, unknown)
		for _, seconds in delays do
			local sent, version, destination, response = pcall(publish, key, universeId, placeId, artifact)
			if sent then
				return version, destination, response
			elseif preflightRefusal(version) == nil then
				error(version, 0)
			end
			wait(seconds)
		end
		return publish(key, universeId, placeId, artifact)
	end
end

return table.freeze(PreparedPublish)
