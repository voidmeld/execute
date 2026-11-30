--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Outcome = require("./lib/release-outcome")

local function probe(result: Outcome.Result, value: number?): Outcome.Probe
	return { result = result, value = value }
end

local function ledger(...: string): string
	local bytes: string? = nil
	for i, result in { ... } do
		bytes = Outcome.record(
			bytes,
			"v" .. i,
			if result == "pass" or result == "slow"
				then probe(result, 12)
				else probe(if result == "refused" then "refused" else "unproven")
		)
	end
	return bytes or ""
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("release outcomes", function()
		test.it("refuses a release after the configured number of unproven ones", function()
			expect(Outcome.refusal(ledger("pass", "unproven"), 2, "New search")):toBeNil()
			expect(Outcome.refusal(ledger("pass", "unproven", "unproven"), 2, "New search")):toBe(
				"release_outcome_unproven:2"
			)
			expect(Outcome.refusal(ledger("unproven", "slow", "unproven"), 2, "New search")):toBeNil()
			expect(Outcome.refusal(nil, 1, "First release")):toBeNil()
		end)

		test.it("refuses after a refused probe until a later release is proven", function()
			local bytes = ledger("refused", "unproven")
			expect(Outcome.refusal(bytes, 9, "New search")):toBe("release_outcome_refused:v1")
			bytes = Outcome.record(bytes, "v2", probe("pass", 3.5))
			expect(Outcome.refusal(bytes, 9, "New search")):toBeNil()
		end)

		test.it("never holds a release whose reason names a fix or an adopter without a limit", function()
			local bytes = ledger("refused", "unproven", "unproven")
			expect(Outcome.refusal(bytes, 1, "Fix: sign-in times out")):toBeNil()
			expect(Outcome.refusal(bytes, 1, "New search; fix: sign-in times out")):toBeNil()
			expect(Outcome.refusal("damaged", 1, "fix: the release record")):toBeNil()
			expect(Outcome.refusal(bytes, nil, "New search")):toBeNil()
			expect(Outcome.refusal(bytes, 1, "Fix:")):toBe("release_outcome_unproven:1")
			expect(Outcome.refusal(bytes, 1, "Prefix: labels")):toBe("release_outcome_unproven:1")
		end)

		test.it("keeps one measured result per release in release order", function()
			local bytes = Outcome.record(nil, "v1", probe(Outcome.classify(31, 30), 31))
			expect(bytes):toBe("v1\tslow\t31\n")
			bytes = Outcome.record(bytes, "v2", probe("unproven"))
			expect(Outcome.record(bytes, "v1", probe("unproven"))):toBe(bytes)
			expect(Outcome.record(bytes, "v1", probe(Outcome.classify(30, 30), 30))):toBe(
				"v1\tpass\t30\nv2\tunproven\t-\n"
			)
			expect(pcall(Outcome.record, bytes, "v3", probe("pass"))):toBe(false)
			expect(pcall(Outcome.refusal, "v1 pass\n", 1, "New search")):toBe(false)
		end)
	end)
end
