--!strict

local json = require("@std/json")
local Candidate = require("../../tools/lib/release-candidate")
local Evidence = require("./place-evidence")
local Journal = require("../../tools/lib/release-journal")
local Publication = require("./place-publication")
local Retention = require("../../tools/lib/ops-retention")

local Transaction = {}

local SETTLE_SECONDS = 120

export type Place = {
	name: string,
	universeId: string,
	placeId: string,
	root: boolean,
	artifact: string,
}
export type Plan = { id: string, commit: string, places: { Place }, candidate: Candidate.Candidate? }
export type Contract = {
	name: string,
	directory: string,
	settleSeconds: number?,
	unknownVersion: ("hold" | "republish")?,
}
export type Host = {
	key: (place: string) -> string?,
	now: () -> number,
	checkout: Candidate.Reader?,
	place: Publication.Host,
	log: ((line: string) -> ())?,
}
export type PlaceStatus = "waiting" | "refused" | "unpublished" | "uncertain" | "unread" | "landed" | "published"
export type PlaceState = { name: string, status: PlaceStatus, attempt: number, version: string? }
export type Status = "missing" | "prepared" | "partial" | "uncertain" | "uploaded" | "published"
export type State = { status: Status, current: boolean, places: { PlaceState } }
export type Outcome = { ok: boolean, reason: string, place: string?, versions: { [string]: string } }

type Row = { [string]: unknown }
type Target = { name: string, universeId: string, placeId: string, root: boolean, sha256: string }
type Manifest = { commit: string, candidate: Candidate.Candidate?, places: { Target } }

local function row(value: unknown): Row
	local result: Row = {}
	if type(value) == "table" then
		for key, entry in value do
			if type(key) == "string" then
				result[key] = entry
			end
		end
	end
	return result
end

local function encode(value: unknown): json.Value
	if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then
		return value
	elseif type(value) ~= "table" then
		return tostring(value)
	end
	local list: { json.Value } = {}
	local object: json.Object = {}
	for key, entry in value do
		if type(key) == "number" then
			table.insert(list, encode(entry))
		elseif type(key) == "string" then
			object[key] = encode(entry)
		end
	end
	return if #list > 0 then list else json.object(object)
end

local function text(value: unknown): string?
	return if type(value) == "string" then value else nil
end

local function plain(value: string): boolean
	return value:match("^[%w_%-]+$") ~= nil
end

function Transaction.identify(_: string, file: string): (string?, string?)
	local name, id = file:match("^([%w_%-]+)%.([%w_%-]+)%.[^/]+$")
	return name, id
end

function Transaction.new(contract: Contract, store: Journal.Store, digest: (string) -> string)
	assert(plain(contract.name), "name the transaction with letters, digits, _ or -")
	local settle = contract.settleSeconds or SETTLE_SECONDS
	assert(settle >= 0, "expected nonnegative settle seconds")

	local function current(name: string): string
		return contract.directory .. "/" .. name .. ".json"
	end
	local function record(name: string, id: string, suffix: string): string
		return Journal.attemptPath(current(name), id, suffix)
	end
	local function payload(name: string, id: string): string
		return Journal.payloadPath(current(name), id, "rbxl")
	end
	local function load(path: string): Row?
		local bytes = store.read(path)
		if bytes == nil then
			return nil
		end
		local ok, value = pcall(json.deserialize, bytes)
		local found = if ok then row(value) else {}
		assert(next(found) ~= nil, "invalid transaction record: " .. path)
		return found
	end
	local function pointer(name: string): string?
		local found = load(current(name))
		return if found then assert(text(found.id), "invalid transaction record: " .. current(name)) else nil
	end

	local function manifest(id: string): Manifest?
		local path = record(contract.name, id, "transaction")
		local found = load(path)
		if found == nil then
			return nil
		end
		local places: { Target } = {}
		if type(found.places) == "table" then
			for _, value in found.places do
				local entry = row(value)
				local name, universeId, placeId = text(entry.name), text(entry.universeId), text(entry.placeId)
				local sha256 = text(entry.sha256)
				if name and universeId and placeId and sha256 and type(entry.root) == "boolean" then
					table.insert(places, {
						name = name,
						universeId = universeId,
						placeId = placeId,
						root = entry.root,
						sha256 = sha256,
					})
				end
			end
		end
		local commit = text(found.commit)
		local count = found.count
		assert(commit and #places > 0 and count == #places, "invalid transaction record: " .. path)
		local candidate: Candidate.Candidate? = nil
		if found.candidate ~= nil then
			local frozen = row(found.candidate)
			local files: { [string]: string } = {}
			for file, value in row(frozen.files) do
				files[file] = assert(text(value), "invalid transaction record: " .. path)
			end
			candidate = {
				commit = assert(text(frozen.commit), "invalid transaction record: " .. path),
				files = files,
			}
		end
		return { commit = commit, candidate = candidate, places = places }
	end

	local function examine(name: string, id: string): PlaceState
		local attempt = 0
		while store.read(record(name, id, "attempt-" .. (attempt + 1))) ~= nil do
			attempt += 1
		end
		local state: PlaceState = { name = name, status = "waiting", attempt = attempt }
		if attempt == 0 then
			return state
		end
		local found = load(record(name, id, "resolution-" .. attempt)) or load(record(name, id, "result-" .. attempt))
		local status = if found then found.status else nil
		state.version = if found then text(found.placeVersionId) else nil
		state.status = if status == "PUBLISHED"
			then "published"
			elseif status == "REFUSED" then "refused"
			elseif status == "UNPUBLISHED" then "unpublished"
			elseif status == "LANDED" then "landed"
			elseif status == "HOLD" and state.version then "unread"
			else "uncertain"
		return state
	end

	local function describe(id: string): State
		local plan = manifest(id)
		local state: State = { status = "missing", current = pointer(contract.name) == id, places = {} }
		if plan == nil then
			return state
		end
		local published, waiting, uncertain = 0, 0, false
		for _, target in plan.places do
			local place = examine(target.name, id)
			table.insert(state.places, place)
			if place.status == "published" then
				published += 1
			elseif place.status == "uncertain" or place.status == "unread" or place.status == "landed" then
				uncertain = true
			else
				waiting += 1
			end
		end
		state.status = if store.read(record(contract.name, id, "complete")) ~= nil
			then "published"
			elseif uncertain then "uncertain"
			elseif published == #plan.places then "uploaded"
			elseif waiting == #plan.places then "prepared"
			else "partial"
		return state
	end

	local function prepare(plan: Plan): string?
		if not plain(plan.id) then
			return "transaction_id_invalid"
		elseif #plan.places == 0 then
			return "transaction_empty"
		end
		local seen: { [string]: boolean } = { [contract.name] = true }
		local targets: { json.Value } = {}
		for _, place in plan.places do
			if not plain(place.name) or seen[place.name] then
				return "transaction_place_name_invalid:" .. place.name
			elseif seen[place.placeId] then
				return "transaction_place_duplicate:" .. place.name
			elseif place.artifact == "" then
				return "transaction_artifact_empty:" .. place.name
			end
			seen[place.name] = true
			seen[place.placeId] = true
			local target: json.Object = {
				name = place.name,
				universeId = place.universeId,
				placeId = place.placeId,
				root = place.root,
				sha256 = digest(place.artifact),
			}
			table.insert(targets, target)
		end
		local document: json.Object = { commit = plan.commit, count = #targets, places = targets }
		local candidate = plan.candidate
		if candidate then
			local files: json.Object = {}
			for path, value in candidate.files do
				files[path] = value
			end
			document.candidate = { commit = candidate.commit, files = files }
		end
		local path = record(contract.name, plan.id, "transaction")
		local bytes = json.serialize(document)
		local recorded = store.read(path)
		local active = pointer(contract.name)
		if recorded ~= nil and not Journal.sameDocument(recorded, bytes) then
			return "transaction_binding_conflict"
		elseif recorded ~= nil and active ~= plan.id then
			return "transaction_superseded:" .. tostring(active)
		end
		for _, place in plan.places do
			local retained = payload(place.name, plan.id)
			if store.read(retained) ~= place.artifact then
				local problem = Journal.write(store, retained, place.artifact)
				if problem then
					return problem .. ":" .. place.name
				end
			end
		end
		if active ~= plan.id then
			local problem = Journal.write(store, current(contract.name), json.serialize({ id = plan.id }))
			if problem then
				return problem
			end
		end
		return Journal.writeOnceDocument(store, path, bytes)
	end

	local function resolve(target: Target, id: string, host: Host): string?
		local state = examine(target.name, id)
		if state.status ~= "uncertain" and state.status ~= "unread" then
			return nil
		end
		local attempt = assert(load(record(target.name, id, "attempt-" .. state.attempt)))
		local key = host.key(target.name)
		if key == nil or key == "" then
			return "credential_missing"
		end
		local observed, problem =
			Evidence.readback(host.place.readPlace, key, target.universeId, target.placeId, target.root)
		if observed == nil then
			return problem or "readback_unavailable"
		end
		local result: json.Object = { id = id, place = target.name, readback = observed }
		if state.status == "unread" then
			result.status = "PUBLISHED"
			result.placeVersionId = state.version
		elseif observed.updateTime ~= attempt.updateTime then
			result.status = "LANDED"
		else
			local since = if type(attempt.at) == "number" then host.now() - attempt.at else 0
			if since < settle then
				return ("publish_unsettled:%ds"):format(math.ceil(settle - since))
			end
			result.status = "UNPUBLISHED"
		end
		if host.log then
			host.log(("%s %s attempt %d: %s"):format(target.name, id, state.attempt, tostring(result.status)))
		end
		return Journal.writeOnce(store, record(target.name, id, "resolution-" .. state.attempt), json.serialize(result))
	end

	local function ready(target: Target, id: string, host: Host): (string, string, string?)
		local artifact = store.read(payload(target.name, id))
		if artifact == nil or digest(artifact) ~= target.sha256 then
			return "", "", "transaction_payload_changed"
		end
		local key = host.key(target.name)
		if key == nil or key == "" then
			return "", "", "credential_missing"
		end
		return artifact, key, nil
	end

	local function upload(target: Target, id: string, host: Host): string?
		local previous = pointer(target.name)
		if previous and previous ~= id then
			local problem = resolve(target, previous, host)
			if problem then
				return problem
			end
		end
		local artifact, key, unready = ready(target, id, host)
		if unready then
			return unready
		end
		local before, unread =
			Evidence.readback(host.place.readPlace, key, target.universeId, target.placeId, target.root)
		if before == nil then
			return unread or "readback_unavailable"
		elseif type(before.updateTime) ~= "string" then
			return "readback_update_time_missing"
		end
		local number = examine(target.name, id).attempt + 1
		local intent: json.Object =
			{ id = id, place = target.name, at = host.now(), updateTime = encode(before.updateTime) }
		local problem = Journal.writeOnce(store, record(target.name, id, "attempt-" .. number), json.serialize(intent))
			or Journal.write(store, current(target.name), json.serialize({ id = id }))
		if problem then
			return problem
		end
		local first = true
		local place = table.clone(host.place)
		place.readPlace = function(token: string, universeId: string, placeId: string): unknown
			if first then
				first = false
				return before
			end
			return host.place.readPlace(token, universeId, placeId)
		end
		local status, reason, facts, version = Publication.run({
			key = key,
			universeId = target.universeId,
			placeId = target.placeId,
			root = target.root,
			artifact = artifact,
		}, place)
		local result: Row = table.clone(facts)
		result.id = id
		result.place = target.name
		result.status = status
		result.reason = reason
		result.placeVersionId = version
		if host.log then
			host.log(("%s %s attempt %d: %s %s"):format(target.name, id, number, status, version or reason))
		end
		local written, unwritten = pcall(
			Journal.writeOnce,
			store,
			record(target.name, id, "result-" .. number),
			json.serialize(encode(result))
		)
		if not written then
			return tostring(unwritten)
		end
		return unwritten or (if status == "PUBLISHED" then nil else reason)
	end

	local function run(id: string, host: Host): Outcome
		local versions: { [string]: string } = {}
		local function stop(reason: string, place: string?): Outcome
			return { ok = false, reason = reason, place = place, versions = versions }
		end
		local plan = manifest(id)
		if plan == nil then
			return stop("transaction_missing")
		end
		local function collect(): Outcome
			for _, target in plan.places do
				versions[target.name] = examine(target.name, id).version
			end
			return { ok = true, reason = "published", versions = versions }
		end
		if store.read(record(contract.name, id, "complete")) ~= nil then
			return collect()
		end
		local active = pointer(contract.name)
		if active ~= id then
			return stop("transaction_superseded:" .. tostring(active))
		end
		local function verify(): string?
			local candidate = plan.candidate
			return if candidate
				then Candidate.problem(candidate, assert(host.checkout, "supply the checkout reader"))
				else nil
		end
		local pending: { Target } = {}
		for _, target in plan.places do
			local problem = resolve(target, id, host)
			local state = examine(target.name, id)
			versions[target.name] = state.version
			if problem then
				return stop(problem, target.name)
			elseif state.status == "landed" and contract.unknownVersion ~= "republish" then
				return stop("published_unknown_version", target.name)
			elseif state.status ~= "published" then
				table.insert(pending, target)
			end
		end
		for _, target in pending do
			local _, _, unready = ready(target, id, host)
			if unready then
				return stop(unready, target.name)
			end
		end
		local moved = if #pending > 0 then verify() else nil
		if moved then
			return stop(moved)
		end
		for _, target in pending do
			local problem = upload(target, id, host)
			versions[target.name] = examine(target.name, id).version
			if problem then
				return stop(problem, target.name)
			end
		end
		moved = verify()
		if moved then
			return stop(moved)
		end
		local problem = Journal.writeOnceDocument(
			store,
			record(contract.name, id, "complete"),
			json.serialize({ id = id, commit = plan.commit })
		)
		return if problem then stop(problem) else collect()
	end

	local function retention(name: string): Retention.Target<string>
		local function published(id: string): (string?, number?, string?)
			local state = examine(name, id)
			if state.status ~= "published" then
				return nil, nil, nil
			end
			local proof = record(name, id, "resolution-" .. state.attempt)
			if store.read(proof) == nil then
				proof = record(name, id, "result-" .. state.attempt)
			end
			return state.version, tonumber(state.version), proof
		end
		return {
			name = name,
			current = function()
				local found: Retention.Set = {}
				for _, id in { pointer(name) or "", pointer(contract.name) or "" } do
					found[id] = true
				end
				return found
			end,
			successVersion = function(id)
				local _, version = published(id)
				return version
			end,
			terminal = published,
			resolved = function()
				return true
			end,
		}
	end

	return { prepare = prepare, run = run, state = describe, retention = retention }
end

return Transaction
