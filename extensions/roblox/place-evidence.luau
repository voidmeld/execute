--!strict
local Fields = require("../../tools/lib/release-fields")
local json = require("@std/json")
local Evidence = {}
local API_BASE = "https://apis.roblox.com"
local MAX_SAFE_INTEGER = 9007199254740991
local READBACK_FIELDS: { string } =
	{ "path", "createTime", "updateTime", "displayName", "serverSize", "root", "universeRuntimeCreation" }
function Evidence.url(universeId: string, placeId: string): string
	return API_BASE .. "/cloud/v2/universes/" .. universeId .. "/places/" .. placeId
end
function Evidence.path(universeId: string, placeId: string): string
	return "universes/" .. universeId .. "/places/" .. placeId
end
function Evidence.exactKeys(value: unknown, allowed: { [string]: boolean }): boolean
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
function Evidence.version(value: unknown): string?
	if type(value) == "number" then
		if value < 1 or value > MAX_SAFE_INTEGER or value % 1 ~= 0 then
			return nil
		end
		return string.format("%.0f", value)
	end
	if
		type(value) ~= "string"
		or not Fields.decimal(value)
		or #value > 16
		or (#value == 16 and value > "9007199254740991")
	then
		return nil
	end
	return value
end
function Evidence.matchesResponse(raw: unknown, version: string): boolean
	local response = Fields.row(raw)
	return Evidence.exactKeys(raw, { status = true, versionNumber = true })
		and response.status == 200
		and Evidence.version(response.versionNumber) == version
end
function Evidence.readback(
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
	local document = Fields.row(place)
	for _, field in READBACK_FIELDS do
		local value: unknown = document[field]
		if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then
			selected[field] = value
		end
	end
	if
		selected.path ~= Evidence.path(universeId, placeId)
		or type(selected.root) ~= "boolean"
		or selected.root ~= expectedRoot
	then
		return nil, "readback_identity_mismatch"
	end
	return selected, nil
end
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
		not Evidence.exactKeys(raw, {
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
	local value = Fields.row(raw)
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
return Evidence
