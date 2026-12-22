--!strict
local Bdd = require("@verify/src/bdd")
local Impacted = require("./impacted-groups")
local PinLinks = require("./pin-links")
local Verify = require("@verify/src/core")

local function lock(versions: { ui: string, base: string, tool: string }): string
	return table.concat({
		"return {",
		"  version = 5,",
		('  dependencies = { ui = "ui@%s" },'):format(versions.ui),
		('  devDependencies = { ["Tool"] = "tool@%s" },'):format(versions.tool),
		"  packages = {",
		('    ["base@%s"] = { rev = "%s", dependencies = {} },'):format(versions.base, versions.base),
		('    ["tool@%s"] = { rev = "%s", dependencies = {} },'):format(versions.tool, versions.tool),
		('    ["ui@%s"] = { rev = "%s", dependencies = { base = "base@%s" } },'):format(
			versions.ui,
			versions.ui,
			versions.base
		),
		"  },",
		"}",
	}, "\n")
end

local BEFORE = lock({ ui = "v1", base = "v1", tool = "v1" })
local files: { [string]: string } = {
	["ui.verify.luau"] = 'require("@ui/Button")',
	["tool.verify.luau"] = 'require("./run")',
	["run.luau"] = 'require("@TOOL")',
	["plain.verify.luau"] = 'require("@std/fs")',
	["vendor.verify.luau"] = 'require("./packages/ui/init")',
	["packages/ui/init.luau"] = "return {}",
}
local groups: { Impacted.Group } = {}
for _, name in { "ui", "tool", "plain", "vendor" } do
	table.insert(groups, { name = name, entries = { name .. ".verify.luau" } })
end
local source = PinLinks.source({
	aliases = {},
	read = function(path)
		return files[path]
	end,
}, BEFORE, { ["packages/ui"] = "ui" })

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("the impact of a pin change", function()
		test.it("names the direct packages whose own entry or whose dependencies changed", function()
			expect(PinLinks.changed(BEFORE, BEFORE)):toEqual({})
			expect(PinLinks.changed(BEFORE, lock({ ui = "v1", base = "v2", tool = "v1" }))):toEqual({ "pin:ui" })
			expect(PinLinks.changed(BEFORE, lock({ ui = "v1", base = "v1", tool = "v2" }))):toEqual({ "pin:tool" })
			expect(PinLinks.changed("", BEFORE)):toEqual({ "pin:tool", "pin:ui" })
			expect(PinLinks.changed(BEFORE, "")):toEqual({ "pin:tool", "pin:ui" })
		end)

		test.it("selects only the groups that reach the package", function()
			local function selected(after: string): { string }
				return (Impacted.select(PinLinks.changed(BEFORE, after), groups, source))
			end
			expect(selected(lock({ ui = "v2", base = "v1", tool = "v1" }))):toEqual({ "ui", "vendor" })
			expect(selected(lock({ ui = "v1", base = "v2", tool = "v1" }))):toEqual({ "ui", "vendor" })
			expect(selected(lock({ ui = "v1", base = "v1", tool = "v2" }))):toEqual({ "tool" })
			expect(source.read("pin:ui") ~= nil):toBe(true)
			expect(source.read("pin:base")):toBeNil()
		end)

		test.it("refuses a lock file that it cannot read", function()
			local refused: { [string]: string } = {
				["return {"] = "no packages table",
				["return { dependencies = { ui = 'ui@v1' }, packages = {} }"] = "has a single quote",
				['return { dependencies = { ui = "ui@v1" }, packages = {} }'] = "does not list ui@v1",
			}
			for text, problem in refused do
				local ok, failure = pcall(PinLinks.changed, BEFORE, text)
				expect(ok):toBe(false)
				expect(tostring(failure)):toContain(problem)
			end
		end)
	end)
end
