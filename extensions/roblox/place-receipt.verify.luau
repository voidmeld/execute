--!strict
local Receipt = require("./place-receipt")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")
local json = require("@std/json")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local contract: Receipt.Contract = {
		name = "place.v1",
		target = "lobby",
		universeId = "1",
		placeId = "2",
		validate = function(row, allowed)
			allowed.operator = true
			return row.operator == "builder" and row.commit == "frozen" and row.attempt ~= nil
		end,
	}
	local function record(status: string): json.Object
		return {
			contract = contract.name,
			target = contract.target,
			universeId = "1",
			placeId = "2",
			commit = "frozen",
			attempt = {},
			operator = "builder",
			status = status,
		}
	end
	local function accepted(row: json.Object): boolean
		return Receipt.decode(json.serialize(row), contract) ~= nil
	end
	test.it("requires destination and adopter binding and rejects undeclared fields", function()
		local row = record("PENDING")
		test.expect(accepted(row)):toBe(true)
		row.readback = {}
		test.expect(accepted(row)):toBe(false)
		row.readback = nil
		row.operator = "unknown"
		test.expect(accepted(row)):toBe(false)
		row.operator = "builder"
		row.placeId = "3"
		test.expect(accepted(row)):toBe(false)
	end)
	test.it("requires complete publication evidence and a verified observation", function()
		local row = record("VERIFIED")
		row.reason = "joined"
		for _, key in
			{
				"placeVersionId",
				"openCloudPreflight",
				"publishResponse",
				"prePublishIdentity",
				"readback",
				"playerObservation",
			}
		do
			test.expect(accepted(row)):toBe(false)
			row[key] = "evidence"
		end
		test.expect(accepted(row)):toBe(true)
		row.status = "PUBLISHED_AWAITING_PLAYER"
		test.expect(accepted(row)):toBe(false)
		row.playerObservation = nil
		test.expect(accepted(row)):toBe(true)
	end)
	test.it("accepts partial failed attempts while rejecting unknown dispositions", function()
		for _, status in { "REFUSED", "AMBIGUOUS", "HOLD" } do
			local row = record(status)
			test.expect(accepted(row)):toBe(false)
			row.reason = "read_failed"
			row.publishFailure = {}
			test.expect(accepted(row)):toBe(true)
			row.status = "UNKNOWN"
			test.expect(accepted(row)):toBe(false)
		end
	end)
end
