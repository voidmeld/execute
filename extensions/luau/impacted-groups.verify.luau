--!strict

local Impacted = require("./impacted-groups")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

local files: { [string]: string } = {
	["tests/Ui.verify.luau"] = 'local Button = require("@src/ui/Button")\nlocal Theme = require("./Theme")',
	["tests/Theme.luau"] = 'return require("../src/ui/palette")',
	["src/ui/Button.luau"] = 'local Text = require("./Text")\nlocal Gone = require("./Gone")',
	["src/ui/Text.luau"] = 'local Shared = require("@shared")\nlocal Tool = require("@tool/x")',
	["src/ui/palette/init.luau"] = 'return require("./colors")',
	["src/ui/colors.luau"] = "return {}",
	["src/shared/init.luau"] = 'return require("@self/strings")',
	["src/shared/strings.luau"] = "return {}",
	["tests/Server.verify.luau"] = 'local Store = require("@src/server/Store")',
	["src/server/Store.luau"] = "return {}",
	["checks/ui.journey"] = 'require("@src/server/Store")',
}

local source: Impacted.Source = {
	read = function(path: string): string?
		return files[path]
	end,
	aliases = { src = "./src", Shared = "src/shared/", tool = "~/.tool" },
}

local groups: { Impacted.Group } = {
	{ name = "ui", entries = { "checks/ui.journey", "tests/Ui.verify.luau" } },
	{ name = "server", entries = { "tests/Server.verify.luau" }, reads = { "^data/" } },
}

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("impacted groups", function()
		it("selects a group whose entries reach a changed file through relative and aliased requires", function()
			for _, path in { "src/ui/Text.luau", "src/shared/strings.luau", "src/ui/colors.luau", "tests/Theme.luau" } do
				local selected, causes = Impacted.select({ "README.md", path }, groups, source)
				expect(selected):toEqual({ "ui" })
				expect(causes.ui):toBe(path)
			end
		end)

		it("selects a group when its entry changes or a required file is deleted", function()
			expect((Impacted.select({ "checks/ui.journey" }, groups, source))):toEqual({ "ui" })
			expect((Impacted.select({ "src/ui/Gone.luau" }, groups, source))):toEqual({ "ui" })
		end)

		it("reads requires from Luau files only and ignores aliases outside the repository", function()
			expect((Impacted.select({ "src/server/Store.luau" }, groups, source))):toEqual({ "server" })
			expect((Impacted.select({ "x" }, groups, source))):toEqual({})
		end)

		it("selects a group for a changed path that matches what it reads at run time", function()
			local selected, causes = Impacted.select({ "data/rows.json" }, groups, source)
			expect(selected):toEqual({ "server" })
			expect(causes.server):toBe("data/rows.json")
		end)

		it("follows the links that a source adds, to files, directories and names", function()
			local first: Impacted.Links = function(path)
				return if path == "src/ui/Text.luau" then { "data/labels.json" } else {}
			end
			local second: Impacted.Links = function(path)
				return if path == "data/labels.json" then { "text/", "pin:fonts" } else {}
			end
			local linked = Impacted.linked(Impacted.linked(source, { first }), { second })
			for _, path in { "data/labels.json", "text/en.txt", "pin:fonts" } do
				expect((Impacted.select({ path }, { groups[1] }, linked))):toEqual({ "ui" })
				expect((Impacted.select({ path }, { groups[1] }, source))):toEqual({})
			end
			expect((Impacted.select({ "texts/en.txt" }, { groups[1] }, linked))):toEqual({})
		end)

		it("keeps declaration order and reads each file once", function()
			local reads: { [string]: number } = {}
			local counted: Impacted.Source = {
				read = function(path: string): string?
					reads[path] = (reads[path] or 0) + 1
					return files[path]
				end,
				aliases = source.aliases,
			}
			local both = { groups[2], groups[1] }
			expect((Impacted.select({ "src/ui/Text.luau", "src/server/Store.luau" }, both, counted))):toEqual({
				"server",
				"ui",
			})
			for path, count in reads do
				expect({ path = path, count = count }):toEqual({ path = path, count = 1 })
			end
		end)

		it("lists string requires in source order", function()
			expect(Impacted.requires("require('./a')\nrequire \"@b/c\"\nrequire(name)")):toEqual({ "./a", "@b/c" })
		end)
	end)
end
