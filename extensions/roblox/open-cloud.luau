--!strict
local json = require("@std/json")
local Evidence = require("./place-evidence")
local Base = require("./cloud-credentials")
export type Metadata = Base.Metadata
export type Response = Base.Response
export type Request = Base.Request
export type Visibility = Base.Visibility
export type CreatorType = Base.CreatorType
export type Policy = Base.Policy
export type Deps = Base.Deps
export type Destination = Base.Destination
export type EntryContent = Base.EntryContent
export type PublishResponse = Base.PublishResponse
export type CredentialReceipt = Base.CredentialReceipt
local view = Base.view
local sequence = Base.sequence
local send = Base.send
local introspect = Base.introspect
local OpenCloud = {
	exactFields = Base.api.exactFields,
	decode = Base.api.decode,
	expirationMillis = Base.api.expirationMillis,
	placeScope = Base.api.placeScope,
	API_BASE = Base.api.API_BASE,
	PLACE_SCOPE = Base.api.PLACE_SCOPE,
	DECISION = Base.api.DECISION,
	PROOF_SOURCE = Base.api.PROOF_SOURCE,
}
local PUBLISH_BACKOFF_SECONDS = { 5, 15 }
local PLACE_READ_SECONDS = 30
local PLACE_READ_BACKOFF_SECONDS = { 2, 5 }
local FAILURE_BODY_BYTES = 500
local GLOBAL_SCOPE = "global"
local ENTRY_PAGE_SIZE = 256
local MAX_LISTED_ENTRIES = 10000
local function auth(key: string, contentType: string?): { [string]: string }
	local headers = { ["x-api-key"] = key, Accept = "application/json" }
	if contentType then
		headers["Content-Type"] = contentType
	end
	return headers
end
local function retry(deps: Deps, delays: { number }, attempt: number, status: number?): boolean
	local delay = delays[attempt]
	if not delay or (status and not (status == 429 or status >= 500)) then
		return false
	end
	deps.sleep(delay)
	return true
end
local function numericId(value: unknown): string?
	return if type(value) ~= "string" or value:match("^[1-9]%d*$") == nil then nil else value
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
	return if visibility == "PRIVATE" or (visibility == "PUBLIC" and allowed == "public") then visibility else nil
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
	local headers = auth(deps.apiKey)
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
	local version = if document then Base.whole(document.fields.versionNumber) else nil
	return if version and version > 0 then version else nil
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
	local response: Response
	local attempts = 0
	repeat
		attempts += 1
		response = send(deps.request, url, "POST", auth(deps.apiKey, "application/octet-stream"), bytes)
	until response.ok or not retry(deps, PUBLISH_BACKOFF_SECONDS, attempts, response.status)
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
		headers = auth(deps.apiKey),
		timeout = PLACE_READ_SECONDS,
	}
	local attempt = 1
	while true do
		local answered, response = pcall(deps.request, Evidence.url(universeId, placeId), metadata)
		if answered and response.ok and response.status == 200 then
			return assert(OpenCloud.decode(response), "place readback malformed")
		end
		if not retry(deps, PLACE_READ_BACKOFF_SECONDS, attempt, if answered then response.status else nil) then
			error(if answered then ("place readback HTTP %d"):format(response.status) else tostring(response), 0)
		end
		attempt += 1
	end
end
local Assets = require("./cloud-assets")
OpenCloud.assetScope = Assets.assetScope
OpenCloud.introspectAssetScope = Assets.introspectAssetScope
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
	local headers = auth(apiKey, if body then "application/json" else nil)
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
