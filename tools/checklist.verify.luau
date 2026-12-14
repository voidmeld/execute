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
		"| C1-CO-05 | Drift | `drift` | source pass: headless only |",
		"| note | not a row | x | pass |",
	}, "\n")
	test.it("counts rows by status and the rows without a scenario", function()
		local rows = Checklist.rows(text, "C1%-%u%u%-%d+")
		test.expect(#rows):toBe(5)
		local tally = Checklist.tally(rows)
		test.expect(tally.counts):toEqual({ partial = 1, fail = 1, unmeasured = 1, pass = 1, ["source-pass"] = 1 })
		test.expect(tally.unscripted):toBe(2)
		test.expect(Checklist.line("total", tally))
			:toBe("total: 5 rows, pass 1, source-pass 1, partial 1, fail 1, unmeasured 1, without scenario 2")
	end)
	test.it("reads source pass with a space or a hyphen and files an unknown status under other", function()
		test.expect(Checklist.status("Source pass, played pending")):toBe("source-pass")
		test.expect(Checklist.status("source-pass")):toBe("source-pass")
		test.expect(Checklist.status("blocked")):toBe("other")
	end)

	local header = "| ID | Requirement | Measure | Scenario | Status |\n| --- | --- | --- | --- | --- |\n"
	local proof = "pass: live=r17 frames=r17/checkpoints/ clips=r17/motion/"
	local function row(id: string, scenario: string, status: string): string
		return ("| %s | Walk | 3 steps | %s | %s |\n"):format(id, scenario, status)
	end
	test.it("reserves acceptance passes for a named live scenario with both captures", function()
		local rows =
			Checklist.ledger(header .. row("P-01", "walk", proof) .. row("P-02", "new: jump", "source-pass: unit"))
		test.expect(Checklist.tally(rows))
			:toEqual({ rows = 2, counts = { pass = 1, ["source-pass"] = 1 }, unscripted = 1 })
		for _, status in
			{
				"pass",
				"pass: run 3",
				"pass: source inspected",
				"pass: live=r17 frames=a",
				"pass: live=r17 clips=b",
				"pass: frames=a clips=b",
				"pass: live=r17 frames=a clips=a",
				"passing",
				"source pass",
				"blocked",
			}
		do
			test.expect(pcall(Checklist.ledger, header .. row("P-01", "walk", status))):toBe(false)
		end
		for _, scenario in { "", "new: walk", "[scenario]", "New:walk" } do
			test.expect(pcall(Checklist.ledger, header .. row("P-01", scenario, proof))):toBe(false)
		end
	end)
	test.it("rejects missing, malformed and duplicate rows instead of reporting a clean ledger", function()
		local valid = row("P-01", "walk", proof)
		for _, text in
			{
				"",
				header,
				valid,
				header .. valid .. valid,
				header .. valid .. "| P-02 | fail |",
				header .. valid .. row("bad", "", "fail"),
			}
		do
			test.expect(pcall(Checklist.ledger, text)):toBe(false)
		end
	end)
end
