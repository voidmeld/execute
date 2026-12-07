--!strict

local Checklist = require("./lib/checklist")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local text = table.concat({
		"| ID | Requirement | Scenario | Status |",
		"| --- | --- | --- | --- |",
		"| C1-CO-01 | Twelve classes | `classes` | partial: four checked |",
		"| C1-CO-02 | Kill time | `new: kill_time` | Fail on record |",
		"| C1-CO-03 | Cue | | unmeasured |",
		"| C1-CO-04 | Ring | `ring` | Pass (run 14) |",
		"| note | not a row | x | pass |",
	}, "\n")
	test.it("counts rows by status and the rows without a scenario", function()
		local rows = Checklist.rows(text, "C1%-%u%u%-%d+")
		test.expect(#rows):toBe(4)
		local tally = Checklist.tally(rows)
		test.expect(tally.counts):toEqual({ partial = 1, fail = 1, unmeasured = 1, pass = 1 })
		test.expect(tally.unscripted):toBe(2)
		test.expect(Checklist.line("total", tally))
			:toBe("total: 4 rows, pass 1, partial 1, fail 1, unmeasured 1, without scenario 2")
	end)
	test.it("files a status it does not know under other", function()
		test.expect(Checklist.status("Source pass, played pending")):toBe("other")
	end)
end
