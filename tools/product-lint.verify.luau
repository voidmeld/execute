--!strict

local Bdd = require("@verify/src/bdd")
local Policy = require("./lib/product-lint")
local Verify = require("@verify/src/core")
local parser = require("@std/syntax/parser")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	test.it("requires imports, aliases and explicit registration of shipped rules", function()
		local pins = { view = "v1" }
		local used: { [string]: boolean } = {}
		local config = Policy.aliases('return { luau = { aliases = { view = "./.lpm/view@v1" } } }')
		local function rules(mount: string)
			return { mount .. "/checks/lint-rules/layout.luau" }
		end
		local paths = rules(".lpm/view@v1")
		Policy.imports(parser.parse('return "require(@view)"').root, used)
		expect(#Policy.audit(pins, config, used, paths, rules)):toBe(1)
		Policy.imports(parser.parse('return require("@view/ui")').root, used)
		expect(#Policy.audit(pins, {}, used, paths, rules)):toBe(1)
		expect(#Policy.audit(pins, config, used, {}, rules)):toBe(1)
		expect(#Policy.audit(pins, config, used, paths, rules)):toBe(0)
	end)
	test.it("never trades a reduction for a new file or category", function()
		local added, removed = Policy.compare({ ["a:view"] = 2, ["b:view"] = 1 }, { ["a:view"] = 1, ["a:input"] = 3 })
		expect(#added):toBe(2)
		expect(removed[1]):toBe("a:input")
	end)
	test.it(
		"rejects Lute-only @alias requires in Rojo-mapped runtime sources while allowing @self and @game",
		function()
			local project = [[{
			"tree": {
				"$className": "DataModel",
				"ReplicatedStorage": {
					"Shared": { "$path": "src/shared" },
					"Packages": { "Facet": { "$path": ".lpm/facet@v1" } }
				},
				"StarterPlayer": {
					"StarterPlayerScripts": {
						"Client": { "$path": "src/client" }
					}
				}
			}
		}]]
			local roots = Policy.rojoRuntimePaths(project)
			expect(roots):toEqual({ "src/client", "src/shared" })
			local sources: { [string]: string } = {
				["src/client/init.client.luau"] = 'local C = require("@compose/src/core")\nlocal S = require("@self/hud")\nreturn C, S\n',
				["src/shared/util.luau"] = 'local P = require("@game/ReplicatedStorage/Packages/Play")\nreturn P\n',
				["src/shared/util.verify.luau"] = 'local V = require("@verify/src/core")\nreturn V\n',
				["tools/check.luau"] = 'local V = require("@verify/src/core")\nreturn V\n',
			}
			local files = {
				"src/client/init.client.luau",
				"src/shared/util.luau",
				"src/shared/util.verify.luau",
				"tools/check.luau",
			}
			local failures = Policy.runtimeAliasAudit(files, function(path: string): string
				return sources[path]
			end, roots)
			expect(#failures):toBe(1)
			expect(failures[1]):toContain("src/client/init.client.luau")
			expect(failures[1]):toContain("@compose")
		end
	)
end
