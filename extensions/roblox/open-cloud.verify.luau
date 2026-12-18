--!strict

local json = require("@std/json")
local OpenCloud = require("./open-cloud")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

local OPERATOR = "4401"
local GROUP = "7702"
local PRIVATE = "1001"
local PUBLIC = "1002"
local PLACE = "3003"
local NOW = 1780000000

local policy: OpenCloud.Policy = {
	operatorUserId = OPERATOR,
	groupId = GROUP,
	universes = { [PRIVATE] = "private", [PUBLIC] = "public" },
	contracts = { refusal = "example.refusal.v1", response = "example.response.v1" },
}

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

local function failure(value: unknown): { [string]: unknown }
	assert(type(value) == "table", "expected a structured failure")
	local row: { [string]: unknown } = {}
	for key, field in value do
		if type(key) == "string" then
			row[key] = field
		end
	end
	return row
end

local NONCE = string.rep("a", 32)

local function assetKey(scopes: { { [string]: unknown } }): { [string]: unknown }
	return { name = "fixture", authorizedUserId = tonumber(OPERATOR), enabled = true, expired = false, scopes = scopes }
end

local function requirement(operation: string): { [string]: unknown }
	return {
		operation = operation,
		expectedAuthorizedUserId = tonumber(OPERATOR),
		requiredGroupId = GROUP,
		nonce = NONCE,
		freezeCommit = "abcdef1",
		nowEpoch = NOW,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("place publication", function()
		it("returns the published version, the destination it checked and the response without pausing", function()
			local deps, record = cloud(PRIVATE, "PRIVATE", { respond({ versionNumber = 241 }) })
			local version, destination, response = OpenCloud.publish(deps, policy, PRIVATE, PLACE, "artifact")
			expect(version):toBe("241")
			expect(destination):toEqual({
				operatorUserId = OPERATOR,
				universeId = PRIVATE,
				group = "groups/" .. GROUP,
				visibility = "PRIVATE",
				scope = "universe-places",
			})
			expect(response):toEqual({ status = 200, versionNumber = 241 })
			expect(record.sent):toBe(1)
			expect(#record.sleeps):toBe(0)
		end)

		it("retries a rate-limited or failing upload with pauses and returns the version that lands", function()
			local deps, record = cloud(PRIVATE, "PRIVATE", {
				refusal(429, "slow down"),
				refusal(503, "unavailable"),
				respond({ versionNumber = 241 }),
			})
			expect((OpenCloud.publish(deps, policy, PRIVATE, PLACE, "artifact"))):toBe("241")
			expect(record.sent):toBe(3)
			expect(record.sleeps):toEqual({ 5, 15 })
		end)

		it("stops after three attempts and reports the last status, attempts, body and checked destination", function()
			local deps, record = cloud(PRIVATE, "PRIVATE", {
				refusal(429, "slow down"),
				refusal(429, "slow down"),
				refusal(429, "slow down"),
			})
			local ok, raised = pcall(OpenCloud.publish, deps, policy, PRIVATE, PLACE, "artifact")
			expect(ok):toBe(false)
			local row = failure(raised)
			expect(row.contract):toBe("example.response.v1")
			expect(row.status):toBe(429)
			expect(row.attempts):toBe(3)
			expect(row.body):toBe("slow down")
			expect(row.message):toBe("Open Cloud HTTP 429: slow down")
			expect(failure(row.openCloudPreflight).visibility):toBe("PRIVATE")
			expect(record.sleeps):toEqual({ 5, 15 })
		end)

		it("does not retry a refusal that repeating cannot fix", function()
			local deps, record = cloud(PRIVATE, "PRIVATE", { refusal(413, "Request entity too large") })
			local ok, raised = pcall(OpenCloud.publish, deps, policy, PRIVATE, PLACE, "artifact")
			expect(ok):toBe(false)
			expect(failure(raised).attempts):toBe(1)
			expect(record.sent):toBe(1)
			expect(#record.sleeps):toBe(0)
		end)

		it("keeps the status and body of a response without a whole positive version", function()
			for _, response in
				{
					{ ok = true, status = 200, headers = {}, body = "<html>proxy error</html>" },
					respond({ versionNumber = 0 }),
					respond({ versionNumber = 2.5 }),
				}
			do
				local deps = cloud(PRIVATE, "PRIVATE", { response })
				local ok, raised = pcall(OpenCloud.publish, deps, policy, PRIVATE, PLACE, "artifact")
				expect(ok):toBe(false)
				local row = failure(raised)
				expect(row.status):toBe(200)
				expect(row.body):toBe(response.body)
				expect(type(row.message) == "string" and row.message ~= ""):toBe(true)
			end
		end)

		it("refuses before any upload when the key or destination fails its preflight", function()
			local cases: { { universe: string, visibility: string, key: { [string]: unknown }?, reason: string } } = {
				{ universe = "9999", visibility = "PRIVATE", reason = "preflight_invalid" },
				{ universe = PRIVATE, visibility = "PUBLIC", reason = "destination_preflight_failed" },
				{
					universe = PRIVATE,
					visibility = "PRIVATE",
					key = placeKey({ PUBLIC }),
					reason = "operator_preflight_failed",
				},
			}
			for _, case in cases do
				local deps, record = cloud(case.universe, case.visibility, {}, case.key)
				local ok, raised = pcall(OpenCloud.publish, deps, policy, case.universe, PLACE, "artifact")
				expect(ok):toBe(false)
				expect(failure(raised)):toEqual({
					contract = "example.refusal.v1",
					reason = case.reason,
					mutationIssued = false,
				})
				expect(record.sent):toBe(0)
			end
		end)
	end)

	describe("key and destination preflight", function()
		it("admits a public destination only where the policy allows public visibility", function()
			local function universe(id: string, visibility: string): { [string]: unknown }
				return { path = "universes/" .. id, group = "groups/" .. GROUP, visibility = visibility }
			end
			expect(OpenCloud.destinationVisibility(universe(PUBLIC, "PUBLIC"), policy, PUBLIC)):toBe("PUBLIC")
			expect(OpenCloud.destinationVisibility(universe(PUBLIC, "PRIVATE"), policy, PUBLIC)):toBe("PRIVATE")
			expect(OpenCloud.destinationVisibility(universe(PRIVATE, "PUBLIC"), policy, PRIVATE)):toBeNil()
			expect(OpenCloud.destinationVisibility(universe(PUBLIC, "UNLISTED"), policy, PUBLIC)):toBeNil()
			expect(OpenCloud.destinationVisibility(universe(PRIVATE, "PRIVATE"), policy, PUBLIC)):toBeNil()
			local owned = universe(PRIVATE, "PRIVATE")
			owned.user = "users/" .. OPERATOR
			expect(OpenCloud.destinationVisibility(owned, policy, PRIVATE)):toBeNil()

			local userPolicy: OpenCloud.Policy = {
				operatorUserId = OPERATOR,
				userId = OPERATOR,
				creatorType = "user",
				universes = { [PRIVATE] = "private", [PUBLIC] = "public" },
				contracts = policy.contracts,
			}
			local userOwned = { path = "universes/" .. PRIVATE, user = "users/" .. OPERATOR, visibility = "PRIVATE" }
			expect(OpenCloud.destinationVisibility(userOwned, userPolicy, PRIVATE)):toBe("PRIVATE")
			expect(OpenCloud.destinationVisibility(universe(PRIVATE, "PRIVATE"), userPolicy, PRIVATE)):toBeNil()
			local wrongUser = { path = "universes/" .. PRIVATE, user = "users/999", visibility = "PRIVATE" }
			expect(OpenCloud.destinationVisibility(wrongUser, userPolicy, PRIVATE)):toBeNil()
			local ambiguous: OpenCloud.Policy = {
				operatorUserId = OPERATOR,
				groupId = GROUP,
				userId = OPERATOR,
				universes = { [PRIVATE] = "private" },
				contracts = policy.contracts,
			}
			expect(OpenCloud.destinationVisibility(userOwned, ambiguous, PRIVATE)):toBeNil()
			expect(OpenCloud.destinationVisibility(universe(PRIVATE, "PRIVATE"), ambiguous, PRIVATE)):toBeNil()
		end)

		it("requires exactly the write place scope for the target universe from an active operator key", function()
			local key = placeKey({ PRIVATE })
			expect(OpenCloud.placeScope(key, policy, PRIVATE, NOW)):toBe(true)
			local scopes = { { name = "universe-places", operations = { "read", "write" }, universeIds = { PRIVATE } } }
			key.scopes = scopes
			expect(OpenCloud.placeScope(key, policy, PRIVATE, NOW)):toBe(false)
			key.scopes = { { name = "universe-places", operations = { "write" }, universeDatastores = { PRIVATE } } }
			expect(OpenCloud.placeScope(key, policy, PRIVATE, NOW)):toBe(false)
			local stranger = placeKey({ PRIVATE })
			stranger.authorizedUserId = 1
			expect(OpenCloud.placeScope(stranger, policy, PRIVATE, NOW)):toBe(false)
			local expired = placeKey({ PRIVATE })
			expired.expirationTimeUtc = "2026-05-28T00:00:00Z"
			expect(OpenCloud.placeScope(expired, policy, PRIVATE, NOW)):toBe(false)
			expired.expirationTimeUtc = "2026-05-30T00:00:00.5Z"
			expect(OpenCloud.placeScope(expired, policy, PRIVATE, NOW)):toBe(true)
		end)

		it("reads key expiry times to the millisecond and rejects impossible dates", function()
			expect(OpenCloud.expirationMillis("1970-01-02T00:00:00.25Z")):toBe(86400250)
			expect(OpenCloud.expirationMillis("2024-02-29T00:00:00Z")):toBe(1709164800000)
			expect(OpenCloud.expirationMillis("2023-02-29T00:00:00Z")):toBeNil()
			expect(OpenCloud.expirationMillis("2024-01-01 00:00:00")):toBeNil()
		end)
	end)

	describe("data store entries", function()
		it("reads an entry's value, decoding a JSON string value, from an escaped entry URL", function()
			local urls: { string } = {}
			local function request(url: string): OpenCloud.Response
				table.insert(urls, url)
				return respond({ value = '{"state":"done"}' })
			end
			local value, problem = OpenCloud.readEntry("fixture", request, PRIVATE, "health/v1", "verdict 1")
			expect(problem):toBeNil()
			expect(failure(value)):toEqual({ state = "done" })
			expect(urls[1]):toBe(
				OpenCloud.API_BASE .. "/cloud/v2/universes/1001/data-stores/health%2Fv1/entries/verdict%201"
			)
		end)

		it("names a missing, unauthorized, failed or malformed read instead of returning a value", function()
			local cases: { { response: OpenCloud.Response, problem: string } } = {
				{ response = refusal(404, "{}"), problem = "missing" },
				{ response = refusal(403, "{}"), problem = "unauthorized" },
				{ response = refusal(500, "{}"), problem = "http_500" },
				{ response = { ok = true, status = 200, headers = {}, body = "not json" }, problem = "malformed" },
			}
			for _, case in cases do
				local value, problem = OpenCloud.readEntry("fixture", function(): OpenCloud.Response
					return case.response
				end, PRIVATE, "store", "entry")
				expect(value):toBeNil()
				expect(problem):toBe(case.problem)
			end
			local _, failed = OpenCloud.readEntry("fixture", function(): OpenCloud.Response
				error("offline")
			end, PRIVATE, "store", "entry")
			expect(failed):toBe("request_failed")
		end)
	end)

	describe("asset credential scope", function()
		local operators = { [assert(tonumber(OPERATOR))] = "operator" }

		it("binds an upload key to the required group and names its operator", function()
			local key = assetKey({ { name = "asset", operations = { "read", "write" }, groupIds = { GROUP } } })
			local receipt, reason = OpenCloud.assetScope(key, requirement("upload_asset"), operators)
			expect(reason):toBe("credential scope is bound to the required group by key introspection")
			assert(receipt ~= nil)
			expect(receipt.operator):toBe("operator")
			expect(receipt.creatorId):toBe(GROUP)
			expect(receipt.assetOperations):toEqual({ "read", "write" })
			expect(receipt.permissionOperations):toBeNil()
		end)

		it("requires read access and a write-only permission scope to grant universe use", function()
			local grant = requirement("grant_asset_universe_use")
			local writeOnly = assetKey({ { name = "asset", operations = { "write" }, groupIds = { GROUP } } })
			expect(select(2, OpenCloud.assetScope(writeOnly, grant, operators))):toBe("asset_scope_operation_missing")
			local noPermission =
				assetKey({ { name = "asset", operations = { "read", "write" }, groupIds = { GROUP } } })
			expect(select(2, OpenCloud.assetScope(noPermission, grant, operators))):toBe("permission_scope_missing")
			local granted = assetKey({
				{ name = "asset", operations = { "read", "write" }, groupIds = { GROUP } },
				{ name = "asset-permissions", operations = { "write" } },
			})
			local receipt = OpenCloud.assetScope(granted, grant, operators)
			assert(receipt ~= nil)
			expect(receipt.permissionOperations):toEqual({ "write" })
		end)

		it("refuses keys that could create user-owned assets or reach beyond the required group", function()
			local cases: { { scope: { [string]: unknown }, reason: string } } = {
				{ scope = { name = "asset", operations = { "write" } }, reason = "creator_target_absent" },
				{
					scope = { name = "asset", operations = { "write" }, groupIds = { GROUP }, userIds = { OPERATOR } },
					reason = "user_owned_fallback_possible",
				},
				{ scope = { name = "asset", operations = { "write" }, groupIds = { "*" } }, reason = "group_wildcard" },
				{
					scope = { name = "asset", operations = { "write" }, groupIds = { "8" } },
					reason = "group_target_mismatch",
				},
				{
					scope = { name = "asset", operations = { "write", "delete" }, groupIds = { GROUP } },
					reason = "asset_scope_operations_excessive",
				},
			}
			for _, case in cases do
				local receipt, reason =
					OpenCloud.assetScope(assetKey({ case.scope }), requirement("upload_asset"), operators)
				expect(receipt):toBeNil()
				expect(reason):toBe(case.reason)
			end
		end)

		it("refuses malformed requirements, unsupported operations and inactive keys before reading scopes", function()
			local key = assetKey({ { name = "asset", operations = { "write" }, groupIds = { GROUP } } })
			local short = requirement("upload_asset")
			short.nonce = "abc"
			expect(select(2, OpenCloud.assetScope(key, short, operators))):toBe("requirement_invalid")
			expect(select(2, OpenCloud.assetScope(key, requirement("delete_asset"), operators))):toBe(
				"operation_unsupported"
			)
			key.enabled = false
			expect(select(2, OpenCloud.assetScope(key, requirement("upload_asset"), operators))):toBe("key_disabled")
			local undated = requirement("upload_asset")
			undated.nowEpoch = nil
			local dated = assetKey({ { name = "asset", operations = { "write" }, groupIds = { GROUP } } })
			dated.expirationTimeUtc = "2030-01-01T00:00:00Z"
			expect(select(2, OpenCloud.assetScope(dated, undated, operators))):toBe("key_expiration_unverifiable")
		end)

		it("introspects the key over the injected request and reports an undecodable answer", function()
			local receipt, reason = OpenCloud.introspectAssetScope("fixture", function(): OpenCloud.Response
				return refusal(401, "unauthorized")
			end, requirement("upload_asset"), operators)
			expect(receipt):toBeNil()
			expect(reason):toBe("introspection_response_undecodable")
			expect(select(
				2,
				OpenCloud.introspectAssetScope("", function(): OpenCloud.Response
					return refusal(401, "unauthorized")
				end, requirement("upload_asset"), operators)
			)):toBe("introspection_deps_invalid")
		end)
	end)
end
