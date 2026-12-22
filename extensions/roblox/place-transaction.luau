--!strict

local json = require("@std/json")
local Candidate = require("../../tools/lib/release-candidate")
local Evidence = require("./place-evidence")
local Journal = require("../../tools/lib/release-journal")
local Publication = require("./place-publication")
local Retention = require("../../tools/lib/ops-retention")

local Transaction = {}

local SETTLE_SECONDS = 120
local CLAIM_SECONDS = 1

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
	uploadSeconds: number,
	settleSeconds: number?,
}
export type Host = {
	key: (place: string) -> string?,
	now: () -> number,
	lock: (work: () -> Outcome) -> Outcome,
	place: Publication.Host,
	log: ((line: string) -> ())?,
}
export type LiveVersion = (placeId: string) -> (number?, string?)
export type PlaceStatus = "waiting" | "uncertain" | "uploaded"
export type PlaceState = { name: string, status: PlaceStatus, attempt: number, version: string? }
export type Status = "missing" | "prepared" | "partial" | "uncertain" | "uploaded" | "complete"
export type State = { status: Status, current: boolean, places: { PlaceState } }
export type Outcome = { ok: boolean, reason: string, place: string?, versions: { [string]: string } }

type Row = { [string]: unknown }
type Target = { name: string, universeId: string, placeId: string, root: boolean, sha256: string }
type Claim = { settled: number, version: number, place: string?, id: string? }
type Manifest = { commit: string, places: { Target } }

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

local function decimal(value: string): boolean
	return value:match("^[1-9]%d*$") ~= nil
end

function Transaction.identify(_: string, file: string): (string?, string?)
	local name, id = file:match("^([%w_%-]+@[%w_%-]+)%.([%w_%-]+)%.[^/]+$")
	return name, id
end

function Transaction.new(contract: Contract, store: Journal.Store, digest: (string) -> string, liveVersion: LiveVersion)
	assert(plain(contract.name), "name the transaction with letters, digits, _ or -")
	local settle = contract.settleSeconds or SETTLE_SECONDS
	assert(settle >= 0, "expected nonnegative settle seconds")
	assert(contract.uploadSeconds > 0, "expected positive upload seconds")
	local current = ("%s/transaction@%s.json"):format(contract.directory, contract.name)

	local function own(id: string, suffix: string): string
		return Journal.attemptPath(current, id, suffix)
	end
	local function canonical(place: string): string
		return ("%s/%s@%s.json"):format(contract.directory, contract.name, place)
	end
	local function record(place: string, id: string, suffix: string): string
		return Journal.attemptPath(canonical(place), id, suffix)
	end
	local function payload(place: string, id: string): string
		return Journal.payloadPath(canonical(place), id, "rbxl")
	end
	local function claim(target: { placeId: string }): string
		return ("%s/place@%s.json"):format(contract.directory, target.placeId)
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
	local function owned(path: string): Row?
		local found = load(path)
		assert(found == nil or text(found.transaction), "not a transaction record: " .. path)
		return found
	end
	local function pointer(): string?
		local found = owned(current)
		return if found then assert(text(found.id), "invalid transaction record: " .. current) else nil
	end
	local function claimed(target: { placeId: string }): (Claim, string?)
		local path = claim(target)
		local found = owned(path)
		if found == nil then
			return { settled = 0, version = 0 }, nil
		end
		local settled, version = found.settled, found.version
		assert(type(settled) == "number" and type(version) == "number", "invalid transaction record: " .. path)
		local foreign = if found.transaction == contract.name
			then nil
			else "place_owned_by_transaction:" .. tostring(found.transaction)
		return { settled = settled, version = version, place = text(found.place), id = text(found.id) }, foreign
	end

	local function manifest(id: string): Manifest?
		local path = own(id, "plan")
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
		return { commit = commit, places = places }
	end

	local function bound(path: string, target: Target, id: string): Row
		local found = assert(load(path))
		assert(
			found.id == id
				and found.transaction == contract.name
				and found.place == target.name
				and found.universeId == target.universeId
				and found.placeId == target.placeId
				and found.sha256 == target.sha256,
			"transaction record names another upload: " .. path
		)
		return found
	end

	local function examine(target: Target, id: string): PlaceState
		local attempt = 0
		while store.read(record(target.name, id, "attempt-" .. (attempt + 1))) ~= nil do
			attempt += 1
			bound(record(target.name, id, "attempt-" .. attempt), target, id)
		end
		local state: PlaceState = { name = target.name, status = "waiting", attempt = attempt }
		if attempt == 0 then
			return state
		end
		state.status = "uncertain"
		local path = record(target.name, id, "result-" .. attempt)
		if store.read(path) == nil then
			return state
		end
		local found = bound(path, target, id)
		state.version = Evidence.version(found.placeVersionId)
		if found.status == "REFUSED" then
			state.status = "waiting"
		elseif state.version and (found.status == "PUBLISHED" or found.status == "HOLD") then
			state.status = "uploaded"
		end
		return state
	end

	local function describe(id: string): State
		local plan = manifest(id)
		local state: State = { status = "missing", current = pointer() == id, places = {} }
		if plan == nil then
			return state
		end
		local counts: { [PlaceStatus]: number } = { waiting = 0, uncertain = 0, uploaded = 0 }
		for _, target in plan.places do
			local place = examine(target, id)
			table.insert(state.places, place)
			counts[place.status] += 1
		end
		state.status = if store.read(own(id, "complete")) ~= nil
			then "complete"
			elseif counts.uncertain > 0 then "uncertain"
			elseif counts.uploaded == #plan.places then "uploaded"
			elseif counts.uploaded == 0 then "prepared"
			else "partial"
		return state
	end

	local function uploaded(place: string, id: string): (string?, number?, string?)
		local plan = manifest(id)
		for _, target in if plan then plan.places else {} do
			if target.name == place then
				local state = examine(target, id)
				if state.status == "uploaded" then
					return state.version, tonumber(state.version), record(place, id, "result-" .. state.attempt)
				end
			end
		end
		return nil, nil, nil
	end

	local function accounted(target: Target): number
		local last, foreign = claimed(target)
		local answered: number? = nil
		if last.place and last.id and not foreign then
			answered = select(2, uploaded(last.place, last.id))
		end
		return math.max(last.version, answered or 0)
	end

	local function readLive(target: { placeId: string }): (number?, string)
		local called, found, problem = pcall(liveVersion, target.placeId)
		if not called then
			return nil, "live_version_unreadable:read_failed"
		elseif type(found) ~= "number" or found < 0 or found % 1 ~= 0 then
			return nil, "live_version_unreadable:" .. (problem or "no_version")
		end
		return found, ""
	end

	local function prepare(plan: Plan, checkout: Candidate.Reader?): string?
		if not plain(plan.id) then
			return "transaction_id_invalid"
		elseif #plan.places == 0 then
			return "transaction_empty"
		end
		local seen: { [string]: boolean } = {}
		local targets: { json.Value } = {}
		for _, place in plan.places do
			if not plain(place.name) or seen[place.name] then
				return "transaction_place_name_invalid:" .. place.name
			elseif not decimal(place.universeId) or not decimal(place.placeId) then
				return "transaction_place_id_invalid:" .. place.name
			elseif seen["@" .. place.placeId] then
				return "transaction_place_duplicate:" .. place.name
			elseif place.artifact == "" then
				return "transaction_artifact_empty:" .. place.name
			end
			local _, foreign = claimed(place)
			if foreign then
				return foreign .. ":" .. place.name
			end
			seen[place.name] = true
			seen["@" .. place.placeId] = true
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
		local path = own(plan.id, "plan")
		local bytes = json.serialize(document)
		if store.read(path) == nil then
			for _, place in plan.places do
				local found, unreadable = readLive(place)
				if found == nil then
					return unreadable .. ":" .. place.name
				end
			end
		end
		local recorded = store.read(path)
		local active = pointer()
		if recorded ~= nil and not Journal.sameDocument(recorded, bytes) then
			return "transaction_binding_conflict"
		elseif recorded ~= nil and active ~= plan.id then
			return "transaction_superseded:" .. tostring(active)
		end
		local candidate = plan.candidate
		if candidate and recorded == nil then
			if candidate.commit ~= plan.commit then
				return "transaction_candidate_commit_differs:" .. candidate.commit
			end
			local frozen: { [string]: boolean } = {}
			for _, sha256 in candidate.files do
				frozen[sha256] = true
			end
			for _, place in plan.places do
				if not frozen[digest(place.artifact)] then
					return "transaction_artifact_not_in_candidate:" .. place.name
				end
			end
			local problem = Candidate.problem(candidate, assert(checkout, "supply the checkout reader"))
			if problem then
				return problem
			end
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
			local problem = Journal.write(store, current, json.serialize({ transaction = contract.name, id = plan.id }))
			if problem then
				return problem
			end
		end
		return Journal.writeOnceDocument(store, path, bytes)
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
		local last, foreign = claimed(target)
		local left = math.ceil(last.settled - host.now())
		return artifact, key, foreign or (if left > 0 then ("publish_unsettled:%ds"):format(left) else nil)
	end

	local function live(target: Target, answered: number?): (number, string?)
		local expected = answered or accounted(target)
		local found, problem = readLive(target)
		if found and found >= expected then
			return found, if found > expected then ("place_changed:%d"):format(found) else nil
		elseif found then
			problem = ("live_version_behind:%d"):format(found)
		end
		return 0, if answered then "unconfirmed:" .. problem else problem
	end

	local function upload(target: Target, id: string, host: Host, replaces: number?): string?
		local artifact, key, unready = ready(target, id, host)
		if unready then
			return unready
		end
		local state = examine(target, id)
		local before, changed = live(target, if state.status == "uploaded" then tonumber(state.version) else nil)
		if changed and (before == 0 or before ~= replaces) then
			return changed
		end
		local number = state.attempt + 1
		local function settles(at: number, version: number): string?
			local document: json.Object =
				{ transaction = contract.name, id = id, place = target.name, settled = at, version = version }
			return Journal.write(store, claim(target), json.serialize(document))
		end
		local function bind(facts: Row): string
			facts.transaction = contract.name
			facts.id = id
			facts.place = target.name
			facts.universeId = target.universeId
			facts.placeId = target.placeId
			facts.sha256 = target.sha256
			return json.serialize(encode(facts))
		end
		local problem = Journal.writeOnce(
			store,
			record(target.name, id, "attempt-" .. number),
			bind({ at = host.now(), replaces = before })
		)
		if problem then
			return problem
		end
		local unsent: string? = nil
		local place = table.clone(host.place)
		place.publish = function(sender, universeId, placeId, bytes)
			local begun = host.now()
			unsent = settles(begun + contract.uploadSeconds + settle, before)
				or (if host.now() > begun + CLAIM_SECONDS then "publish_claim_slow" else nil)
			assert(unsent == nil, unsent)
			return host.place.publish(sender, universeId, placeId, bytes)
		end
		local status, reason, facts, version = Publication.run({
			key = key,
			universeId = target.universeId,
			placeId = target.placeId,
			root = target.root,
			artifact = artifact,
		}, place)
		if unsent then
			status, reason, facts = "REFUSED", unsent, {}
		end
		local ended = host.now()
		local answered = status == "PUBLISHED" or status == "HOLD"
		local result = table.clone(facts)
		result.status = status
		result.reason = reason
		result.placeVersionId = version
		result.at = ended
		if host.log then
			host.log(("%s %s attempt %d: %s %s"):format(target.name, id, number, status, version or reason))
		end
		problem = Journal.writeOnce(store, record(target.name, id, "result-" .. number), bind(result))
			or settles(
				if status == "REFUSED" then ended else ended + settle,
				if answered then tonumber(version) or before else before
			)
		return problem or (if answered then nil else reason)
	end

	local function finish(id: string, host: Host, replaces: { [string]: number }): Outcome
		local versions: { [string]: string } = {}
		local function stop(reason: string, place: string?): Outcome
			return { ok = false, reason = reason, place = place, versions = versions }
		end
		local plan = manifest(id)
		if plan == nil then
			return stop("transaction_missing")
		end
		local function superseded(): string?
			local active = pointer()
			return if active == id then nil else "transaction_superseded:" .. tostring(active)
		end
		local problem = superseded()
		if problem then
			return stop(problem)
		end
		local pending: { Target } = {}
		for _, target in plan.places do
			local state = examine(target, id)
			local ours = if state.status == "uploaded" then tonumber(state.version) else nil
			versions[target.name] = state.version
			local found, changed = live(target, ours)
			local accepted = found > 0 and found == replaces[target.name]
			if changed and not accepted then
				return stop(changed, target.name)
			elseif changed or not ours then
				table.insert(pending, target)
				local _, _, unready = ready(target, id, host)
				if unready then
					return stop(unready, target.name)
				end
			end
		end
		for _, target in pending do
			problem = superseded()
			if problem then
				return stop(problem)
			end
			problem = upload(target, id, host, replaces[target.name])
			versions[target.name] = examine(target, id).version
			if problem then
				return stop(problem, target.name)
			end
		end
		for _, target in plan.places do
			problem = select(2, live(target, tonumber(versions[target.name])))
			if problem then
				return stop(problem, target.name)
			end
		end
		problem = superseded()
			or Journal.writeOnceDocument(store, own(id, "complete"), json.serialize({ id = id, commit = plan.commit }))
		return if problem then stop(problem) else { ok = true, reason = "published", versions = versions }
	end

	local function run(id: string, host: Host, replaces: { [string]: number }?): Outcome
		return host.lock(function()
			return finish(id, host, replaces or {})
		end)
	end

	local function retention(place: string): Retention.Target<string>
		return {
			name = contract.name .. "@" .. place,
			current = function()
				local found: Retention.Set = { [pointer() or ""] = true }
				return found
			end,
			successVersion = function(id)
				return (select(2, uploaded(place, id)))
			end,
			terminal = function(id)
				return uploaded(place, id)
			end,
			resolved = function()
				return true
			end,
		}
	end

	return { prepare = prepare, run = run, state = describe, retention = retention }
end

return Transaction
