--!strict

local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local task = require("@std/task")
local Jobs = require("./place-jobs")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.it("bounds overlapping jobs and keeps receipts in input order", function()
		local active, peak = 0, 0
		local results = Jobs.run({ 1, 2, 3, 4, 5 }, 2, function(place: number): string
			active += 1
			peak = math.max(peak, active)
			task.wait(if place == 1 then 0.03 else 0.001)
			active -= 1
			return "receipt" .. place
		end)
		expect(peak):toBe(2)
		expect(active):toBe(0)
		for index = 1, 5 do
			expect(results[index]):toEqual({ ok = true, value = "receipt" .. index })
		end
	end)

	test.it("drains every job and reports multiple errors", function()
		local results = Jobs.run({ "a", "b", "c" }, 1, function(place: string): string
			if place ~= "b" then
				error(place, 0)
			end
			return place
		end)
		expect(results):toEqual({
			{ ok = false, reason = "a" },
			{ ok = true, value = "b" },
			{ ok = false, reason = "c" },
		})
	end)

	test.it("rejects invalid limits before starting work and accepts empty lists", function()
		local function work(place: string): string
			return place
		end
		for _, limit in { 0, -1, 1.5, math.huge } do
			local ok = pcall(function()
				Jobs.run({ "a" }, limit, work)
			end)
			expect(ok):toBe(false)
		end
		expect(Jobs.run({}, 6, work)):toEqual({})
	end)
end
