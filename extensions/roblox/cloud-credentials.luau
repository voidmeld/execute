--!strict
local json = require("@std/json")
local OpenCloud = {}

OpenCloud.API_BASE = "https://apis.roblox.com"
OpenCloud.PLACE_SCOPE = "universe-places"
OpenCloud.DECISION = "CREDENTIAL_SCOPE_BOUND"
OpenCloud.PROOF_SOURCE = "api_key_introspection"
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
local SCOPE_OPTIONAL: { [string]: boolean } = {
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
local Shape = require("@verify/src/core/shape")
local function whole(value: unknown): number?
	return if type(value) == "number" and Shape.nonnegativeInteger(value) then value else nil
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

local api = OpenCloud

return {
	MAX_SCOPE_OPERATIONS = MAX_SCOPE_OPERATIONS,
	MAX_SCOPE_RESOURCES = MAX_SCOPE_RESOURCES,
	MIN_NONCE_LENGTH = MIN_NONCE_LENGTH,
	MIN_COMMIT_LENGTH = MIN_COMMIT_LENGTH,
	MAX_COMMIT_LENGTH = MAX_COMMIT_LENGTH,
	ASSET_SCOPE = ASSET_SCOPE,
	PERMISSION_SCOPE = PERMISSION_SCOPE,
	WILDCARD = WILDCARD,
	RESOURCE_IDENTIFIERS = RESOURCE_IDENTIFIERS,
	SCOPE_OPTIONAL = SCOPE_OPTIONAL,
	view = view,
	exact = exact,
	sequence = sequence,
	strings = strings,
	records = records,
	whole = whole,
	keyProblem = keyProblem,
	keyRecord = keyRecord,
	send = send,
	introspect = introspect,
	api = api,
}
