--!strict
local Host = require("./test-host")
local fs = require("@std/fs")
local OpenCloud = require("../extensions/roblox/open-cloud")
local json = require("@std/json")
local Verify = require("@verify/src/core")
local Fixtures = {}
function Fixtures.expectContains(text: string, ...: string)
	for _, fragment in { ... } do
		Verify.expect(text):toContain(fragment)
	end
end
function Fixtures.writer(root: string): (path: string, text: string) -> string
	return function(path, text)
		local file = root .. "/" .. path
		fs.createDirectory(assert(file:match("^(.*)/")), { makeParents = true })
		fs.writeStringToFile(file, text)
		return file
	end
end
function Fixtures.gitRepo(git: (string, ...string) -> string, home: string, origin: string, repo: string)
	Host.clone(git, home, origin, repo)
	Host.seed(git, fs.writeStringToFile, repo)
end
function Fixtures.landingSandbox(git: (string, ...string) -> string, home: string)
	local origin, repo, trees = home .. "/origin.git", home .. "/repo", home .. "/trees"
	Fixtures.gitRepo(git, home, origin, repo)
	return origin, repo, trees
end
function Fixtures.expectErr(ok: boolean, problem: unknown): unknown
	Verify.expect(ok):toBe(false)
	return problem
end
function Fixtures.expectMatch(fragment: string, ok: boolean, problem: unknown)
	Fixtures.expectContains(tostring(Fixtures.expectErr(ok, problem)), fragment)
end
local OPERATOR = "4401"
local GROUP = "7702"
local NOW = 1780000000
local function placeKey(universes: { string }): { [string]: unknown }
	return {
		name = "fixture",
		authorizedUserId = tonumber(OPERATOR),
		enabled = true,
		expired = false,
		scopes = { { name = "universe-places", operations = { "write" }, universeIds = universes } },
	}
end
local function encode(value: unknown): string
	if type(value) == "table" then
		local parts: { string } = {}
		local items: { [number]: unknown } = {}
		for key, item in value do
			if type(key) == "number" then
				items[key] = item
			else
				table.insert(parts, json.serialize(tostring(key)) .. ":" .. encode(item))
			end
		end
		if #items > 0 then
			for index = 1, #items do
				table.insert(parts, encode(items[index]))
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	elseif type(value) == "string" or type(value) == "number" or type(value) == "boolean" then
		return json.serialize(value)
	end
	return "null"
end
local function respond(value: { [string]: unknown }): OpenCloud.Response
	return { ok = true, status = 200, headers = {}, body = encode(value) }
end
local function refusal(status: number, body: string): OpenCloud.Response
	return { ok = false, status = status, body = body, headers = {} }
end
type Record = { sent: number, sleeps: { number } }
local function cloud(
	universe: string,
	visibility: string,
	uploads: { OpenCloud.Response },
	key: { [string]: unknown }?
): (OpenCloud.Deps, Record)
	local record: Record = { sent = 0, sleeps = {} }
	return {
		apiKey = "fixture",
		now = function(): number
			return NOW
		end,
		request = function(url: string): OpenCloud.Response
			if string.find(url, "introspect", 1, true) then
				return respond(key or placeKey({ universe }))
			elseif string.find(url, "/versions?", 1, true) then
				record.sent += 1
				return assert(table.remove(uploads, 1), "no scripted upload response")
			end
			return respond({ path = "universes/" .. universe, group = "groups/" .. GROUP, visibility = visibility })
		end,
		sleep = function(seconds: number)
			table.insert(record.sleeps, seconds)
		end,
	},
		record
end
Fixtures.placeKey = placeKey
Fixtures.encode = encode
Fixtures.respond = respond
Fixtures.refusal = refusal
Fixtures.cloudMock = cloud
return Fixtures
