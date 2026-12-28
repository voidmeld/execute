--!strict
local Receipt = require("./place-receipt")
local spec = require("../../tools/spec")
local json = require("@std/json")

return spec(function(it, expect)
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
	it("requires destination and adopter binding and rejects undeclared fields", function()
		local row = record("PENDING")
		expect(accepted(row)):toBe(true)
		row.readback = {}
		expect(accepted(row)):toBe(false)
		row.readback = nil
		row.operator = "unknown"
		expect(accepted(row)):toBe(false)
		row.operator = "builder"
		row.placeId = "3"
		expect(accepted(row)):toBe(false)
	end)
	it("requires complete publication evidence and a verified observation", function()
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
			expect(accepted(row)):toBe(false)
			row[key] = "evidence"
		end
		expect(accepted(row)):toBe(true)
		row.status = "PUBLISHED_AWAITING_PLAYER"
		expect(accepted(row)):toBe(false)
		row.playerObservation = nil
		expect(accepted(row)):toBe(true)
	end)
	it("accepts partial failed attempts while rejecting unknown dispositions", function()
		for _, status in { "REFUSED", "AMBIGUOUS", "HOLD" } do
			local row = record(status)
			expect(accepted(row)):toBe(false)
			row.reason = "read_failed"
			row.publishFailure = {}
			expect(accepted(row)):toBe(true)
			row.status = "UNKNOWN"
			expect(accepted(row)):toBe(false)
		end
	end)
end)
