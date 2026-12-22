--!strict
local Bdd = require("@verify/src/bdd")
local Impacted = require("../luau/impacted-groups")
local ProjectLinks = require("./project-links")
local Verify = require("@verify/src/core")

local LOBBY = [[{
	"name": "lobby",
	"globIgnorePaths": ["**/*.verify.luau", "places/lobby/notes/**", "shared/draft?.luau"],
	"tree": {
		"$className": "DataModel",
		"ReplicatedStorage": { "Shared": { "$path": "shared" } },
		"ServerScriptService": {
			"Main": { "$path": "places/lobby/main.server.luau" },
			"Later": { "$path": { "optional": "places/lobby/later" } },
			"Library": { "$path": "libraries/ui" }
		}
	}
}]]
local files: { [string]: string } = {
	["lobby.project.json"] = LOBBY,
	["places/arena/arena.project.json"] = '{ "tree": { "Arena": { "$path": "." }, "Shared": { "$path": "../../shared" } } }',
	["libraries/ui/default.project.json"] = '{ "tree": { "$path": "../../ui-source" } }',
	["shared/init.luau"] = 'return require("@rules/score")',
	["shared/draft1.luau"] = "",
	["shared/deep/score.verify.luau"] = "",
	["shared/score.verify.luau"] = "",
	["places/lobby/main.server.luau"] = "",
	["places/arena/arena.server.luau"] = "",
	["ui-source/Button.luau"] = "",
	["rules/score.luau"] = "",
	["lobby.verify.luau"] = 'boot("lobby.project.json", "missing.project.json")',
	["arena.verify.luau"] = "boot('places/arena/arena.project.json')",
}
local paths: { string } = {}
for path in files do
	table.insert(paths, path)
end

local function read(path: string): string?
	return files[path]
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("Rojo projects as impact inputs", function()
		test.it("lists what a project mounts, without its ignored paths", function()
			local mounted = ProjectLinks.mounts("lobby.project.json", LOBBY, paths)
			table.sort(mounted)
			expect(mounted):toEqual({
				"libraries/ui/default.project.json",
				"places/lobby/later",
				"places/lobby/later/",
				"places/lobby/main.server.luau",
				"shared/init.luau",
			})
		end)

		test.it("selects a check by the project that it names and the code that project reaches", function()
			local groups: { Impacted.Group } = {
				{ name = "lobby", entries = { "lobby.verify.luau" } },
				{ name = "arena", entries = { "arena.verify.luau" } },
			}
			local function selected(path: string): { string }
				local known = table.clone(paths)
				table.insert(known, path)
				local source = Impacted.linked(
					{ read = read, aliases = { rules = "rules" } },
					{ ProjectLinks.links(read, known) }
				)
				return (Impacted.select({ path }, groups, source))
			end
			expect(selected("shared/init.luau")):toEqual({ "lobby", "arena" })
			expect(selected("rules/score.luau")):toEqual({ "lobby", "arena" })
			expect(selected("shared/removed.luau")):toEqual({ "lobby", "arena" })
			expect(selected("lobby.project.json")):toEqual({ "lobby" })
			expect(selected("places/lobby/later/new.luau")):toEqual({ "lobby" })
			expect(selected("ui-source/Button.luau")):toEqual({ "lobby" })
			expect(selected("places/arena/arena.server.luau")):toEqual({ "arena" })
			expect(selected("shared/draft1.luau")):toEqual({ "arena" })
			expect(selected("places/lobby/notes/a.luau")):toEqual({})
			expect(selected("shared-old/init.luau")):toEqual({})
		end)

		test.it("refuses a project that it cannot read", function()
			local refused: { [string]: string } = {
				["[]"] = "is not a project",
				["{}"] = "has no tree",
				['{ "tree": { "A": { "$path": "../../outside" } } }'] = "leaves the repository",
				['{ "globIgnorePaths": [1], "tree": {} }'] = "not text",
			}
			for text, problem in refused do
				local ok, failure = pcall(ProjectLinks.mounts, "a/b.project.json", text, paths)
				expect(ok):toBe(false)
				expect(tostring(failure)):toContain(problem)
			end
		end)
	end)
end
