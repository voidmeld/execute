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
local function fields(value: unknown): { [string]: unknown }
	local result: { [string]: unknown } = {}
	if type(value) == "table" then
		for name, entry in value do
			if type(name) == "string" then
				result[name] = entry
			end
		end
	end
	return result
end

local function validPublishResponse(raw: unknown, version: string): boolean
	if type(raw) ~= "table" then
		return false
	end
	local response = fields(raw)
	return exactKeys(raw, { status = true, versionNumber = true })
		and response.status == 200
		and positiveVersion(response.versionNumber) == version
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
	local document = fields(place)
	for _, field in READBACK_FIELDS do
		local value: unknown = document[field]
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
Evidence.exactKeys = exactKeys

export type PreparedPaths = { read buildOutput: string, read projectFile: string, read identityFile: string }
export type PreparedBytes = { read artifact: string, read projectBytes: string, read identityBytes: string }

function Evidence.prepared(paths: PreparedPaths, bytes: PreparedBytes, hash: (string) -> string)
	return {
		artifactPath = paths.buildOutput,
		artifactSha256 = hash(bytes.artifact),
		artifactBytes = #bytes.artifact,
		projectPath = paths.projectFile,
		projectSha256 = hash(bytes.projectBytes),
		buildIdentityPath = paths.identityFile,
		buildIdentitySha256 = hash(bytes.identityBytes),
	}
end

function Evidence.matchesPrepared(raw: unknown, paths: PreparedPaths, isDigest: (unknown) -> boolean): boolean
	if
		not exactKeys(raw, {
			artifactPath = true,
			artifactSha256 = true,
			artifactBytes = true,
			projectPath = true,
			projectSha256 = true,
			buildIdentityPath = true,
			buildIdentitySha256 = true,
		})
	then
		return false
	end
	local value = fields(raw)
	return value.artifactPath == paths.buildOutput
		and value.projectPath == paths.projectFile
		and value.buildIdentityPath == paths.identityFile
		and isDigest(value.artifactSha256)
		and isDigest(value.projectSha256)
		and isDigest(value.buildIdentitySha256)
		and type(value.artifactBytes) == "number"
		and value.artifactBytes >= 1
		and value.artifactBytes % 1 == 0
end
Evidence.version = positiveVersion
Evidence.path = placePath
Evidence.url = placeUrl
Evidence.matchesResponse = validPublishResponse
Evidence.readback = readback
return Evidence
