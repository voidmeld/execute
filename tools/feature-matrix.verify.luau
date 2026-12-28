--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Matrix = require("./lib/feature-matrix")

local GRADES = { "broken", "rough", "good" }
local MATRIX: Matrix.Matrix = {
	columns = {
		{ name = "Feature" },
		{ name = "Rows" },
		{
			name = "Check",
			check = function(cell)
				return if cell == "gap" or Matrix.link(cell) then nil else "link a check"
			end,
		},
		{
			name = "Grade",
			check = function(cell)
				local _, problem = Matrix.lowest(cell, GRADES)
				return problem
			end,
		},
	},
	title = "Feature",
	ids = "Rows",
	gap = function(row)
		return row.cells.Check == "gap"
	end,
}
local HEADER = "| Feature | Rows | Check | Grade |\n| --- | --- | --- | --- |\n"

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("feature matrix", function()
		it("maps features to acceptance rows and names what is unmapped", function()
			local text = "# Map\n\n"
				.. HEADER
				.. "| Open a door | A-1, A-2 | [door](door.luau) | good / rough |\n"
				.. "| Sing \\| hum | A-2 | gap | good |\n"
			local report = Matrix.audit({ { path = "map.md", text = text } }, { "A-1", "A-2", "A-3" }, MATRIX)
			expect(report.findings):toEqual({})
			expect(report.coverage["A-2"]):toEqual({ "map.md:5 Open a door", "map.md:6 Sing \\| hum" })
			expect(report.unmapped):toEqual({ "A-3" })
			expect(Matrix.line("features", report)):toBe("features: 2 features, unmapped rows 1, gaps 1, findings 0")
		end)

		it("reports the row, column and failing fact", function()
			local text = HEADER .. "| Run | B-9 | none | great |\n| Short | A-1 |\n"
			local report = Matrix.audit({ { path = "map.md", text = text } }, { "A-1" }, MATRIX)
			local facts: { string } = {}
			for _, finding in report.findings do
				table.insert(facts, finding.line .. " " .. finding.fact)
			end
			expect(facts):toEqual({
				"3 Run: Check: link a check",
				"3 Run: Grade: unknown grade great",
				"3 Run cites unknown row B-9",
				"4 needs 4 columns",
			})
		end)

		it("ignores other tables and fenced examples and refuses a file without the table", function()
			local text = "| Other | Table |\n| --- | --- |\n| x | y |\n```\n" .. HEADER .. "| a | b | c | d |\n```\n"
			local report = Matrix.audit({ { path = "map.md", text = text } }, {}, MATRIX)
			expect(report.rows):toBe(0)
			expect(report.findings):toEqual({ { path = "map.md", line = 1, fact = "has no feature table" } })
		end)

		it("returns the lowest named grade", function()
			expect((Matrix.lowest("good / broken / rough", GRADES))):toBe("broken")
			expect((Matrix.lowest("", GRADES))):toBe(nil)
		end)
	end)
end
