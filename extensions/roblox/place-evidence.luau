--!strict
local json = require("@std/json")
local Evidence = {}
local API_BASE = "https://apis.roblox.com"
local MAX_SAFE_INTEGER = 9007199254740991
local READBACK_FIELDS: { string } =
	{ "path", "createTime", "updateTime", "displayName", "serverSize", "root", "universeRuntimeCreation" }
local function placeUrl(universeId: string, placeId: string): string
	return API_BASE .. "/cloud/v2/universes/" .. universeId .. "/places/" .. placeId
end

local function placePath(universeId: string, placeId: string): string
	return "universes/" .. universeId .. "/places/" .. placeId
end
local function exactKeys(value: unknown, allowed: { [string]: boolean }): boolean
	if type(value) ~= "table" or getmetatable(value) ~= nil then
		return false
	end
	for key in value do
		if type(key) == "string" and allowed[key] ~= true then
			return false
		elseif type(key) ~= "string" and type(key) ~= "userdata" then
			return false
		end
	end
	return true
end

local function positiveVersion(value: unknown): string?
	if type(value) == "number" then
		if value < 1 or value > MAX_SAFE_INTEGER or value % 1 ~= 0 then
			return nil
		end
		return string.format("%.0f", value)
	end
	if
		type(value) ~= "string"
		or string.match(value, "^[1-9]%d*$") == nil
		or #value > 16
		or (#value == 16 and value > "9007199254740991")
	then
		return nil
	end
	return value
end
local function validPublishResponse(raw: unknown, version: string): boolean
	if type(raw) ~= "table" then
		return false
	end
	local value: { [string]: unknown } = raw
	return exactKeys(value, { status = true, versionNumber = true })
		and value.status == 200
		and positiveVersion(value.versionNumber) == version
end
local function readback(
	readPlace: (string, string, string) -> unknown,
	key: string,
	universeId: string,
	placeId: string,
	expectedRoot: boolean
): (json.Object?, string?)
	local observed, place = pcall(readPlace, key, universeId, placeId)
	if not observed or type(place) ~= "table" or getmetatable(place) ~= nil then
		return nil, "readback_unavailable"
	end
	local selected: json.Object = {}
	local document: { [string]: unknown } = place
	for _, field in READBACK_FIELDS do
		local value = document[field]
		if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then
			selected[field] = value
		end
	end
	if
		selected.path ~= placePath(universeId, placeId)
		or type(selected.root) ~= "boolean"
		or selected.root ~= expectedRoot
	then
		return nil, "readback_identity_mismatch"
	end
	return selected, nil
end
Evidence.version = positiveVersion
Evidence.path = placePath
Evidence.url = placeUrl
Evidence.matchesResponse = validPublishResponse
Evidence.readback = readback
return Evidence
