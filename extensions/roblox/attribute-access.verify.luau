--!strict
local Access = require("./attribute-access")
local Legacy = require("../luau/attribute-access")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("attribute access", function()
		it("preserves the original require path", function()
			expect(Legacy.configure == Access.configure):toBe(true)
		end)
		it("checks configured receivers, carried keys and bounded writes", function()
			local check = Access.configure({
				stringLimit = 4,
				boundedCalls = { "bounded(" },
				protectedReceivers = { "actor" },
				protectedNames = { Label = true },
				excludedPaths = {},
			})
			expect(check.lintFile("example", 'actor:SetAttribute("X", true)')[1].rule):toBe(
				"raw-player-attribute-write"
			)
			expect(check.lintFile("example", 'node:GetAttribute("Label")')[1].rule):toBe("raw-carried-read")
			expect(#check.lintFile("example", 'node:SetAttribute("X", bounded(value))')):toBe(0)
			expect(#check.lintFile("example", 'node:SetAttribute("X", "12345")')):toBe(1)
		end)
	end)
end
