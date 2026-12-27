--!strict
local json = require("@std/json")
local Evidence = require("./place-evidence")

local OpenCloud = {}

OpenCloud.API_BASE = "https://apis.roblox.com"
OpenCloud.PLACE_SCOPE = "universe-places"
OpenCloud.DECISION = "CREDENTIAL_SCOPE_BOUND"
OpenCloud.PROOF_SOURCE = "api_key_introspection"

local PUBLISH_ATTEMPTS = 3
local PUBLISH_BACKOFF_SECONDS = { 5, 15 }
local PLACE_READ_SECONDS = 30
local PLACE_READ_BACKOFF_SECONDS = { 2, 5 }
local FAILURE_BODY_BYTES = 500
local GLOBAL_SCOPE = "global"
local ENTRY_PAGE_SIZE = 256
local MAX_LISTED_ENTRIES = 10000
local MAX_SCOPES = 64
local MAX_SCOPE_UNIVERSES = 16
local MAX_SCOPE_OPERATIONS = 8
local MAX_SCOPE_RESOURCES = 16
local MIN_NONCE_LENGTH = 32
local MIN_COMMIT_LENGTH = 7
local MAX_COMMIT_LENGTH = 64
local ASSET_SCOPE = "asset"
local PERMISSION_SCOPE = "asset-permissions"
local WILDCARD = "*"
local RESOURCE_IDENTIFIERS = { "userIds", "groupIds", "universeIds" }
local KEY_FIELDS = { name = true, authorizedUserId = true, scopes = true, enabled = true, expired = true }
local KEY_OPTIONAL = { expirationTimeUtc = true }
local SCOPE_OPTIONAL = {
	operations = true,
	userIds = true,
	groupIds = true,
	universeIds = true,
	universeDatastores = true,
	resource = true,
}

export type Metadata = { method: string?, body: string?, headers: { [string]: string }?, timeout: number? }
export type Response = { ok: boolean, status: number, body: string, headers: { [string]: string } }
export type Request = (url: string, metadata: Metadata) -> Response
export type Visibility = "private" | "public"
export type CreatorType = "group" | "user"
export type Policy = {
	operatorUserId: string,
	groupId: string?,
	userId: string?,
	creatorType: CreatorType?,
	universes: { [string]: Visibility },
	contracts: { refusal: string, response: string },
}
export type Deps = { apiKey: string, request: Request, now: () -> number, sleep: (seconds: number) -> () }
export type Destination = {
	operatorUserId: string,
	universeId: string,
	group: string?,
	user: string?,
	visibility: string,
	scope: string,
}
export type EntryContent = { value: json.Value, users: { json.Value }?, attributes: json.Object? }
export type PublishResponse = { status: number, versionNumber: number }
export type CredentialReceipt = {
	schemaVersion: number,
	decision: string,
	proofSource: string,
	operation: string,
	nonce: string,
	freezeCommit: string,
	operator: string?,
	authorizedUserId: number,
	creatorTargetExplicit: boolean,
	creatorType: string,
	creatorId: string,
	userOwnedFallbackPossible: boolean,
	groupScopes: { string },
	assetOperations: { string },
	permissionOperations: { string }?,
}

type View = { fields: { [string]: unknown }, items: { [number]: unknown }, length: number, other: boolean }

local function view(value: unknown): View?
	if type(value) ~= "table" or getmetatable(value) ~= nil then
		return nil
	end
	local result: View = { fields = {}, items = {}, length = 0, other = false }
	for key, field in value do
		if type(key) == "string" then
			result.fields[key] = field
		elseif type(key) == "number" then
			result.items[key] = field
		elseif type(key) ~= "userdata" then
			result.other = true
		end
	end
	result.length = #result.items
	return result
end

local function size(set: { [string]: boolean }): number
	local total = 0
	for _ in set do
		total += 1
	end
	return total
end

local function exact(record: View, required: { [string]: boolean }, optional: { [string]: boolean }?): boolean
	local extra = optional or {}
	if record.other or next(record.items) ~= nil then
		return false
	end
	local seen = 0
	for key in record.fields do
		if required[key] ~= true and extra[key] ~= true then
			return false
		end
		seen += 1
	end
	for key in required do
		if record.fields[key] == nil then
			return false
		end
	end
	return seen <= size(required) + size(extra)
end

function OpenCloud.exactFields(
	value: unknown,
	required: { [string]: boolean },
	optional: { [string]: boolean }?
): boolean
	local record = view(value)
	return record ~= nil and exact(record, required, optional)
end

local function sequence(value: unknown): { unknown }?
	local list = view(value)
	if list == nil or list.other or next(list.fields) ~= nil then
		return nil
	end
	local result: { unknown } = {}
	local keys = 0
	for key, item in list.items do
		if key < 1 or key > list.length or key ~= math.floor(key) then
			return nil
		end
		result[key] = item
		keys += 1
	end
	return if keys == list.length then result else nil
end

local function strings(value: unknown, limit: number): { string }?
	local list = sequence(value)
	if list == nil or #list > limit then
		return nil
	end
	local result: { string } = {}
	local seen: { [string]: boolean } = {}
	for index, item in list do
		if type(item) ~= "string" or item == "" or seen[item] then
			return nil
		end
		seen[item] = true
		result[index] = item
	end
	return result
end

local function records(value: unknown): ({ View }?, string?)
	local list = sequence(value)
	if list == nil then
		return nil, "scopes_malformed"
	elseif #list < 1 then
		return nil, "scopes_empty"
	elseif #list > MAX_SCOPES then
		return nil, "scopes_excessive"
	end
	local result: { View } = {}
	for index, entry in list do
		local record = view(entry)
		if record == nil or record.other or next(record.items) ~= nil then
			return nil, "scope_malformed"
		end
		result[index] = record
	end
	return result, nil
end

function OpenCloud.decode(response: unknown): { [string]: unknown }?
	local envelope = view(response)
	if envelope == nil or not exact(envelope, { ok = true, status = true, body = true, headers = true }) then
		return nil
	end
	local status, body = envelope.fields.status, envelope.fields.body
	if
		envelope.fields.ok ~= true
		or type(status) ~= "number"
		or status ~= math.floor(status)
		or status < 200
		or status >= 300
		or type(body) ~= "string"
		or view(envelope.fields.headers) == nil
	then
		return nil
	end
	local ok, value = pcall(json.deserialize, body)
	local object = if ok then view(value) else nil
	if object == nil or object.other or next(object.items) ~= nil then
		return nil
	end
	return object.fields
end

local function leap(year: number): boolean
	return year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)
end

function OpenCloud.expirationMillis(value: unknown): number?
	if type(value) ~= "string" then
		return nil
	end
	local year, month, day, hour, minute, second, fraction =
		value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)%.(%d%d?%d?)Z$")
	if year == nil then
		year, month, day, hour, minute, second = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)Z$")
		fraction = ""
	end
	local y, m, d = tonumber(year), tonumber(month), tonumber(day)
	local h, min, s = tonumber(hour), tonumber(minute), tonumber(second)
	if y == nil or m == nil or d == nil or h == nil or min == nil or s == nil then
		return nil
	end
	if y < 1970 or m < 1 or m > 12 or h > 23 or min > 59 or s > 59 then
		return nil
	end
	local monthDays = { 31, if leap(y) then 29 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
	if d < 1 or d > monthDays[m] then
		return nil
	end
	local days = d - 1
	for current = 1970, y - 1 do
		days += if leap(current) then 366 else 365
	end
	for current = 1, m - 1 do
		days += monthDays[current]
	end
	local decimal = fraction or ""
	local millis = tonumber(decimal:sub(1, 3) .. string.rep("0", math.max(0, 3 - #decimal))) or 0
	return (days * 86400 + h * 3600 + min * 60 + s) * 1000 + millis
end

local function whole(value: unknown): number?
	if type(value) ~= "number" or value ~= math.floor(value) or value < 0 or value >= math.huge then
		return nil
	end
	return value
end

local function keyProblem(key: { [string]: unknown }, operatorUserId: number, now: number?): string?
	local user = whole(key.authorizedUserId)
	if user == nil or user <= 0 then
		return "authorized_user_invalid"
	elseif user ~= operatorUserId then
		return "authorized_user_mismatch"
	elseif key.enabled ~= true then
		return "key_disabled"
	elseif key.expired ~= false then
		return "key_expired"
	elseif key.expirationTimeUtc ~= nil then
		local expiry = OpenCloud.expirationMillis(key.expirationTimeUtc)
		if expiry == nil then
			return "key_expiration_invalid"
		elseif now == nil then
			return "key_expiration_unverifiable"
		elseif expiry <= now * 1000 then
			return "key_expiration_passed"
		end
	end
	return nil
end

local function keyRecord(value: unknown): { [string]: unknown }?
	local record = view(value)
	return if record ~= nil and exact(record, KEY_FIELDS, KEY_OPTIONAL) then record.fields else nil
end

function OpenCloud.placeScope(value: unknown, policy: Policy, universeId: string, now: number): boolean
	local key = keyRecord(value)
	local operator = tonumber(policy.operatorUserId)
	if key == nil or whole(now) == nil or type(key.name) ~= "string" or operator == nil then
		return false
	end
	if keyProblem(key, operator, now) ~= nil then
		return false
	end
	local scopes = records(key.scopes)
	if scopes == nil then
		return false
	end
	local seen: { [string]: boolean } = {}
	local matched = 0
	for _, scope in scopes do
		local name = scope.fields.name
		if type(name) ~= "string" or name == "" or seen[name] then
			return false
		end
		seen[name] = true
		if name == OpenCloud.PLACE_SCOPE then
			matched += 1
			local operations = strings(scope.fields.operations, MAX_SCOPE_OPERATIONS)
			local universes = strings(scope.fields.universeIds, MAX_SCOPE_UNIVERSES)
			if
				not exact(scope, { name = true, operations = true, universeIds = true })
				or operations == nil
				or #operations ~= 1
				or operations[1] ~= "write"
				or universes == nil
				or #universes < 1
				or not table.find(universes, universeId)
			then
				return false
			end
			for _, id in universes do
				if id:match("^[1-9]%d*$") == nil then
					return false
				end
			end
		end
	end
	return matched == 1
end

local function numericId(value: unknown): string?
	if type(value) ~= "string" or value:match("^[1-9]%d*$") == nil then
		return nil
	end
	return value
end

local function policyOwner(policy: Policy): (CreatorType?, string?)
	local hasGroup = policy.groupId ~= nil
	local hasUser = policy.userId ~= nil
	if hasGroup and hasUser then
		return nil, nil
	end
	local kind: CreatorType? = policy.creatorType
	if kind == nil then
		kind = if hasUser then "user" elseif hasGroup then "group" else nil
	end
	if kind == "group" then
		local id = numericId(policy.groupId)
		if id == nil or hasUser then
			return nil, nil
		end
		return "group", id
	elseif kind == "user" then
		local id = numericId(policy.userId)
		if id == nil or hasGroup then
			return nil, nil
		end
		return "user", id
	end
	return nil, nil
end

function OpenCloud.destinationVisibility(value: unknown, policy: Policy, universeId: string): string?
	local universe = view(value)
	local kind, ownerId = policyOwner(policy)
	if universe == nil or kind == nil or ownerId == nil then
		return nil
	end
	local allowed = policy.universes[universeId]
	local visibility = universe.fields.visibility
	local ownerMatches = if kind == "group"
		then universe.fields.user == nil and universe.fields.group == "groups/" .. ownerId
		else universe.fields.group == nil and universe.fields.user == "users/" .. ownerId
	if
		allowed == nil
		or universe.fields.path ~= "universes/" .. universeId
		or not ownerMatches
		or type(visibility) ~= "string"
	then
		return nil
	end
	if visibility == "PRIVATE" or (visibility == "PUBLIC" and allowed == "public") then
		return visibility
	end
	return nil
end

local function send(request: Request, url: string, method: string, headers: { [string]: string }, body: string?)
	local metadata: Metadata = { method = method, headers = headers, body = body }
	return request(url, metadata)
end

local function introspect(apiKey: string, request: Request): (boolean, unknown)
	local headers = { Accept = "application/json", ["Content-Type"] = "application/json" }
	return pcall(
		send,
		request,
		OpenCloud.API_BASE .. "/api-keys/v1/introspect",
		"POST",
		headers,
		json.serialize({ apiKey = apiKey })
	)
end

function OpenCloud.preflight(deps: Deps, policy: Policy, universeId: string): (Destination?, string?)
	if deps.apiKey == "" or policy.universes[universeId] == nil then
		return nil, "preflight_invalid"
	end
	local now = deps.now()
	local introspected, key = introspect(deps.apiKey, deps.request)
	if not introspected or not OpenCloud.placeScope(OpenCloud.decode(key), policy, universeId, now) then
		return nil, "operator_preflight_failed"
	end
	local headers = { ["x-api-key"] = deps.apiKey, Accept = "application/json" }
	local read, universe =
		pcall(send, deps.request, OpenCloud.API_BASE .. "/cloud/v2/universes/" .. universeId, "GET", headers, nil)
	local visibility = if read
		then OpenCloud.destinationVisibility(OpenCloud.decode(universe), policy, universeId)
		else nil
	local kind, ownerId = policyOwner(policy)
	if type(visibility) ~= "string" or kind == nil or ownerId == nil then
		return nil, "destination_preflight_failed"
	end
	return {
		operatorUserId = policy.operatorUserId,
		universeId = universeId,
		group = if kind == "group" then "groups/" .. ownerId else nil,
		user = if kind == "user" then "users/" .. ownerId else nil,
		visibility = visibility,
		scope = OpenCloud.PLACE_SCOPE,
	},
		nil
end

local function versionNumber(value: unknown): number?
	local document = view(value)
	local version = if document ~= nil then document.fields.versionNumber else nil
	if type(version) ~= "number" or version ~= version or version < 1 or version >= math.huge then
		return nil
	end
	return if version == math.floor(version) then version else nil
end

function OpenCloud.publish(
	deps: Deps,
	policy: Policy,
	universeId: string,
	placeId: string,
	bytes: string
): (string, Destination, PublishResponse)
	local destination, refusal = OpenCloud.preflight(deps, policy, universeId)
	if destination == nil then
		error({ contract = policy.contracts.refusal, reason = refusal, mutationIssued = false }, 0)
	end
	local url = ("%s/universes/v1/%s/places/%s/versions?versionType=Published"):format(
		OpenCloud.API_BASE,
		universeId,
		placeId
	)
	local response: Response = { ok = false, status = 0, body = "", headers = {} }
	local attempts = 0
	for attempt = 1, PUBLISH_ATTEMPTS do
		attempts = attempt
		response = send(deps.request, url, "POST", {
			["x-api-key"] = deps.apiKey,
			Accept = "application/json",
			["Content-Type"] = "application/octet-stream",
		}, bytes)
		if response.ok or not (response.status == 429 or response.status >= 500) or attempt == PUBLISH_ATTEMPTS then
			break
		end
		deps.sleep(PUBLISH_BACKOFF_SECONDS[attempt])
	end
	local decoded, value = pcall(function(): unknown
		if not response.ok then
			error(("Open Cloud HTTP %d: %s"):format(response.status, response.body:sub(1, FAILURE_BODY_BYTES)), 0)
		end
		local parsed = json.deserialize(response.body)
		if type(parsed) ~= "table" then
			error("Open Cloud returned malformed JSON", 0)
		end
		return parsed
	end)
	local version = if decoded then versionNumber(value) else nil
	if version == nil then
		error({
			contract = policy.contracts.response,
			status = response.status,
			attempts = attempts,
			message = if decoded then "response carried no valid versionNumber" else tostring(value),
			body = response.body:sub(1, FAILURE_BODY_BYTES),
			openCloudPreflight = destination,
		}, 0)
	end
	return tostring(version), destination, { status = response.status, versionNumber = version }
end

function OpenCloud.readPlace(deps: Deps, universeId: string, placeId: string): { [string]: unknown }
	local metadata: Metadata = {
		method = "GET",
		headers = { ["x-api-key"] = deps.apiKey, Accept = "application/json" },
		timeout = PLACE_READ_SECONDS,
	}
	local attempt = 1
	while true do
		local answered, response = pcall(deps.request, Evidence.url(universeId, placeId), metadata)
		if answered and response.ok and response.status == 200 then
			return assert(OpenCloud.decode(response), "place readback malformed")
		end
		local transient = not answered or response.status == 429 or response.status >= 500
		local delay = PLACE_READ_BACKOFF_SECONDS[attempt]
		if delay == nil or not transient then
			error(if answered then ("place readback HTTP %d"):format(response.status) else tostring(response), 0)
		end
		deps.sleep(delay)
		attempt += 1
	end
end

type Requirement = {
	operation: string,
	expectedAuthorizedUserId: number,
	requiredGroupId: string,
	nonce: string,
	freezeCommit: string,
	nowEpoch: number?,
}

local function requirementOf(value: unknown): Requirement?
	local record = view(value)
	if record == nil then
		return nil
	end
	local fields = record.fields
	local operation, group, nonce, commit = fields.operation, fields.requiredGroupId, fields.nonce, fields.freezeCommit
	local user, now = whole(fields.expectedAuthorizedUserId), whole(fields.nowEpoch)
	if
		type(operation) ~= "string"
		or user == nil
		or user <= 0
		or type(group) ~= "string"
		or group:match("^[1-9]%d*$") == nil
		or type(nonce) ~= "string"
		or nonce:match("^[a-f0-9]+$") == nil
		or #nonce < MIN_NONCE_LENGTH
		or type(commit) ~= "string"
		or commit:match("^[a-f0-9]+$") == nil
		or #commit < MIN_COMMIT_LENGTH
		or #commit > MAX_COMMIT_LENGTH
		or (fields.nowEpoch ~= nil and now == nil)
	then
		return nil
	end
	return {
		operation = operation,
		expectedAuthorizedUserId = user,
		requiredGroupId = group,
		nonce = nonce,
		freezeCommit = commit,
		nowEpoch = now,
	}
end

local function scopesByName(value: unknown): ({ [string]: { [string]: unknown } }?, string?)
	local scopes, problem = records(value)
	if scopes == nil then
		return nil, problem
	end
	local byName: { [string]: { [string]: unknown } } = {}
	for _, scope in scopes do
		local name = scope.fields.name
		if not exact(scope, { name = true }, SCOPE_OPTIONAL) or type(name) ~= "string" or name == "" then
			return nil, "scope_malformed"
		elseif byName[name] ~= nil then
			return nil, "scope_duplicated"
		end
		byName[name] = scope.fields
	end
	return byName, nil
end

local function operationsOf(
	scope: { [string]: unknown },
	prefix: string,
	optional: { [string]: boolean },
	required: { string },
	allowed: { [string]: boolean }
): ({ string }?, string)
	if not OpenCloud.exactFields(scope, { name = true, operations = true }, optional) then
		return nil, prefix .. "_scope_fields_unexpected"
	end
	local operations = strings(scope.operations, MAX_SCOPE_OPERATIONS)
	if operations == nil or #operations < 1 then
		return nil, prefix .. "_scope_operations_malformed"
	end
	for _, operation in required do
		if not table.find(operations, operation) then
			return nil, prefix .. "_scope_operation_missing"
		end
	end
	for _, granted in operations do
		if not allowed[granted] then
			return nil, prefix .. "_scope_operations_excessive"
		end
	end
	return operations, ""
end

local function assetTarget(scope: { [string]: unknown }, groupId: string): string?
	if scope.userIds ~= nil then
		local users = strings(scope.userIds, MAX_SCOPE_RESOURCES)
		if users == nil then
			return "asset_scope_user_ids_malformed"
		elseif table.find(users, WILDCARD) then
			return "user_owned_fallback_wildcard"
		elseif #users > 0 then
			return "user_owned_fallback_possible"
		end
	end
	if scope.groupIds == nil then
		return "creator_target_absent"
	end
	local groups = strings(scope.groupIds, MAX_SCOPE_RESOURCES)
	if groups == nil or #groups < 1 then
		return "asset_scope_group_ids_malformed"
	elseif table.find(groups, WILDCARD) then
		return "group_wildcard"
	elseif #groups ~= 1 or groups[1] ~= groupId then
		return "group_target_mismatch"
	end
	return nil
end

local function breadth(byName: { [string]: { [string]: unknown } }, permissions: boolean): string?
	for name, scope in byName do
		if name ~= ASSET_SCOPE and (not permissions or name ~= PERMISSION_SCOPE) then
			continue
		end
		if scope.universeDatastores ~= nil then
			return "scope_resource_unverifiable"
		end
		for _, identifier in RESOURCE_IDENTIFIERS do
			if scope[identifier] ~= nil then
				local items = strings(scope[identifier], MAX_SCOPE_RESOURCES)
				if items == nil or table.find(items, WILDCARD) then
					return "scope_wildcard_resource"
				end
			end
		end
	end
	return nil
end

function OpenCloud.assetScope(
	introspection: unknown,
	rawRequirement: unknown,
	operators: { [number]: string }
): (CredentialReceipt?, string)
	local requirement = requirementOf(rawRequirement)
	if requirement == nil then
		return nil, "requirement_invalid"
	end
	local permissions = requirement.operation == "grant_asset_universe_use"
	if not permissions and requirement.operation ~= "upload_asset" then
		return nil, "operation_unsupported"
	elseif view(introspection) == nil then
		return nil, "response_not_object"
	end
	local key = keyRecord(introspection)
	if key == nil then
		return nil, "response_fields_unexpected"
	elseif type(key.name) ~= "string" then
		return nil, "response_name_invalid"
	end
	local problem = keyProblem(key, requirement.expectedAuthorizedUserId, requirement.nowEpoch)
	if problem ~= nil then
		return nil, problem
	end
	local byName, scopesProblem = scopesByName(key.scopes)
	if byName == nil then
		return nil, scopesProblem or "scopes_malformed"
	end
	local assetScope = byName[ASSET_SCOPE]
	if assetScope == nil then
		return nil, "asset_scope_missing"
	end
	local assetOperations, assetProblem = operationsOf(
		assetScope,
		"asset",
		{ userIds = true, groupIds = true },
		if permissions then { "write", "read" } else { "write" },
		{ read = true, write = true }
	)
	if assetOperations == nil then
		return nil, assetProblem
	end
	local permissionOperations: { string }? = nil
	if permissions then
		local permissionScope = byName[PERMISSION_SCOPE]
		if permissionScope == nil then
			return nil, "permission_scope_missing"
		end
		local permissionProblem: string
		permissionOperations, permissionProblem = operationsOf(
			permissionScope,
			"permission",
			{},
			{ "write" },
			{ write = true }
		)
		if permissionOperations == nil then
			return nil, permissionProblem
		end
	end
	local target = assetTarget(assetScope, requirement.requiredGroupId) or breadth(byName, permissions)
	if target ~= nil then
		return nil, target
	end
	local user = requirement.expectedAuthorizedUserId
	return {
		schemaVersion = 1,
		decision = OpenCloud.DECISION,
		proofSource = OpenCloud.PROOF_SOURCE,
		operation = requirement.operation,
		nonce = requirement.nonce,
		freezeCommit = requirement.freezeCommit,
		operator = operators[user],
		authorizedUserId = user,
		creatorTargetExplicit = true,
		creatorType = "Group",
		creatorId = requirement.requiredGroupId,
		userOwnedFallbackPossible = false,
		groupScopes = { requirement.requiredGroupId },
		assetOperations = assetOperations,
		permissionOperations = permissionOperations,
	},
		"credential scope is bound to the required group by key introspection"
end

function OpenCloud.introspectAssetScope(
	apiKey: string,
	request: Request,
	requirement: unknown,
	operators: { [number]: string }
): (CredentialReceipt?, string)
	if apiKey == "" then
		return nil, "introspection_deps_invalid"
	end
	local introspected, response = introspect(apiKey, request)
	if not introspected then
		return nil, "introspection_request_failed"
	end
	local decoded = OpenCloud.decode(response)
	if decoded == nil then
		return nil, "introspection_response_undecodable"
	end
	return OpenCloud.assetScope(decoded, requirement, operators)
end

local function escape(value: string): string
	return (
		value:gsub("[^%w%-_%.~]", function(char: string): string
			return ("%%%02X"):format(string.byte(char))
		end)
	)
end

local function exchange(
	request: Request,
	url: string,
	method: string,
	apiKey: string,
	body: string?
): ({ [string]: unknown }?, string?)
	local headers = { ["x-api-key"] = apiKey, Accept = "application/json" }
	if body then
		headers["Content-Type"] = "application/json"
	end
	local called, response = pcall(send, request, url, method, headers, body)
	if not called then
		return nil, "request_failed"
	elseif response.status == 404 then
		return nil, "missing"
	elseif response.status == 401 or response.status == 403 then
		return nil, "unauthorized"
	elseif not response.ok or response.status ~= 200 then
		return nil, ("http_%d"):format(response.status)
	end
	local decoded, parsed = pcall(json.deserialize, response.body)
	local document = if decoded then view(parsed) else nil
	if document == nil then
		return nil, "malformed"
	end
	return document.fields, nil
end

function OpenCloud.liveVersion(apiKey: string, request: Request, placeId: string): (number?, string?)
	local url = ("%s/assets/v1/assets/%s/versions?maxPageSize=50&filter=%s"):format(
		OpenCloud.API_BASE,
		escape(placeId),
		escape("published == true")
	)
	local fields, problem = exchange(request, url, "GET", apiKey, nil)
	if not fields then
		return nil, if problem == "unauthorized" then "unauthorized:asset:read" else problem
	end
	local rows = if fields.assetVersions == nil then {} else sequence(fields.assetVersions)
	if rows == nil then
		return nil, "malformed"
	end
	local newest = 0
	local previous = math.huge
	for _, row in rows do
		local version = view(row)
		local path = if version then version.fields.path else nil
		local asset, number = (if type(path) == "string" then path else ""):match("^assets/(%d+)/versions/(%d+)$")
		local value = tonumber(number)
		if not version or asset ~= placeId or not value then
			return nil, "malformed"
		elseif value >= previous then
			return nil, "order_unknown"
		end
		previous = value
		if version.fields.published == true and newest == 0 then
			newest = value
		end
	end
	if newest == 0 and type(fields.nextPageToken) == "string" and fields.nextPageToken ~= "" then
		return nil, "incomplete"
	end
	return newest, nil
end

local function entriesUrl(universeId: string, store: string, scope: string?): string
	return ("%s/cloud/v2/universes/%s/data-stores/%s%s/entries"):format(
		OpenCloud.API_BASE,
		escape(universeId),
		escape(store),
		if scope then "/scopes/" .. escape(scope) else ""
	)
end

function OpenCloud.entryUrl(universeId: string, store: string, entry: string, scope: string?): string
	return entriesUrl(universeId, store, scope) .. "/" .. escape(entry)
end

function OpenCloud.readEntry(
	apiKey: string,
	request: Request,
	universeId: string,
	store: string,
	entry: string,
	scope: string?
): (unknown, string?)
	local fields, problem = exchange(request, OpenCloud.entryUrl(universeId, store, entry, scope), "GET", apiKey, nil)
	if not fields then
		return nil, problem
	end
	local value = fields.value
	if type(value) == "string" then
		local inner, nested = pcall(json.deserialize, value)
		return if inner then nested else nil, nil
	end
	return value, nil
end

function OpenCloud.listEntries(
	apiKey: string,
	request: Request,
	universeId: string,
	store: string,
	prefix: string,
	scope: string?
): ({ string }?, string?)
	local within = scope or GLOBAL_SCOPE
	local filter = if prefix == ""
		then ""
		else "&filter=" .. escape(("id.startsWith(%s)"):format(json.serialize(prefix)))
	local base = ("%s?maxPageSize=%d%s"):format(entriesUrl(universeId, store, within), ENTRY_PAGE_SIZE, filter)
	local ids: { string } = {}
	local seen: { [string]: boolean } = {}
	local token = ""
	repeat
		local url = if token == "" then base else base .. "&pageToken=" .. escape(token)
		local fields, problem = exchange(request, url, "GET", apiKey, nil)
		if not fields then
			return nil, problem
		end
		local rows = if fields.dataStoreEntries == nil then {} else sequence(fields.dataStoreEntries)
		if rows == nil then
			return nil, "malformed"
		end
		for _, row in rows do
			local entry = view(row)
			local id = if entry then entry.fields.id else nil
			if type(id) ~= "string" then
				return nil, "malformed"
			end
			local name = if id:sub(1, #within + 1) == within .. "/" then id:sub(#within + 2) else id
			if name:sub(1, #prefix) == prefix then
				table.insert(ids, name)
			end
		end
		if #ids > MAX_LISTED_ENTRIES then
			return nil, "too_many"
		end
		local following = fields.nextPageToken
		token = if type(following) == "string" then following else ""
		if seen[token] then
			return nil, "malformed"
		end
		seen[token] = token ~= ""
	until token == ""
	return ids, nil
end

function OpenCloud.writeEntry(
	apiKey: string,
	request: Request,
	universeId: string,
	store: string,
	entry: string,
	content: EntryContent,
	scope: string?
): string?
	local document: json.Object = { value = content.value, users = content.users, attributes = content.attributes }
	local url = OpenCloud.entryUrl(universeId, store, entry, scope) .. "?allowMissing=true"
	local _, problem = exchange(request, url, "PATCH", apiKey, json.serialize(document))
	return problem
end

return OpenCloud
