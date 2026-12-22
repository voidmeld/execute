--!strict
local Bdd = require("@verify/src/bdd")
local Impacted = require("./impacted-groups")
local ScanRoots = require("./scan-roots")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("declared scan roots", function()
		test.it("reads one declared list and refuses anything it cannot read whole", function()
			local cases: { { text: string, roots: { string }?, problem: string? } } = {
				{ text = "return 1" },
				{ text = "local SCAN_ROOTS = { \"docs\", 'src/ui', }", roots = { "docs", "src/ui" } },
				{ text = 'local SCAN_ROOTS: { string } = {\n\t"docs",\n}', roots = { "docs" } },
				{ text = "local SCAN_ROOTS = {}", problem = "scan_roots_invalid" },
				{ text = "local SCAN_ROOTS = roots()", problem = "scan_roots_invalid" },
				{ text = 'local SCAN_ROOTS = { "docs", EXTRA }', problem = "scan_roots_invalid" },
				{ text = 'local SCAN_ROOTS = { "docs" .. suffix }', problem = "scan_roots_invalid" },
				{ text = 'local SCAN_ROOTS = { "../other" }', problem = "scan_root_invalid:../other" },
				{ text = 'local SCAN_ROOTS = { "/etc" }', problem = "scan_root_invalid:/etc" },
				{ text = 'local SCAN_ROOTS = { "docs//a" }', problem = "scan_root_invalid:docs//a" },
			}
			for _, case in cases do
				local roots, problem = ScanRoots.declared(case.text)
				expect(roots):toEqual(case.roots)
				expect(problem):toBe(case.problem)
			end
		end)

		test.it("asks a file that calls a scanner to declare what it scans", function()
			local scanners = { "fs.listDirectory", "collect" }
			expect(ScanRoots.problem('fs.listDirectory("docs")', scanners)):toBe("scan_roots_missing:fs.listDirectory")
			expect(ScanRoots.problem('collect ("docs")', scanners)):toBe("scan_roots_missing:collect")
			expect(ScanRoots.problem('recollect("docs")', scanners)):toBeNil()
			expect(ScanRoots.problem('local SCAN_ROOTS = { "docs" }\ncollect(SCAN_ROOTS)', scanners)):toBeNil()
			expect(ScanRoots.problem("local SCAN_ROOTS = {}\ncollect(SCAN_ROOTS)", scanners)):toBe("scan_roots_invalid")
		end)

		test.it("selects a group for a change, a new file or a deletion below a root that it reaches", function()
			local files: { [string]: string } = {
				["docs.verify.luau"] = 'require("./reader")',
				["reader.luau"] = 'local SCAN_ROOTS = { "docs" }',
			}
			local function read(path: string): string?
				return files[path]
			end
			local source = Impacted.linked({ read = read, aliases = {} }, { ScanRoots.links(read) })
			local groups: { Impacted.Group } = { { name = "docs", entries = { "docs.verify.luau" } } }
			local expected: { [string]: boolean } =
				{ ["docs/new.md"] = true, ["docs/a/b.md"] = true, ["docs-old/a.md"] = false }
			for path, selected in expected do
				expect(#Impacted.select({ path }, groups, source) == 1):toBe(selected)
			end
			files["reader.luau"] = "local SCAN_ROOTS = roots()"
			local ok, problem = pcall(Impacted.select, { "docs/a.md" }, groups, source)
			expect(ok):toBe(false)
			expect(tostring(problem)):toContain("reader.luau: scan_roots_invalid")
		end)
	end)
end
