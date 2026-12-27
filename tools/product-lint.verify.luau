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
	test.it("splits Rojo runtime files from host files and fetches pinned definitions once", function()
		local runtime, other = Policy.runtimeFiles({
			"src/shared/util.luau",
			"src/shared/util.verify.luau",
			"src/sharedness.luau",
			"tools/check.luau",
			"./src/client/main.client.luau",
			"packages/src/shared/x.luau",
		}, { "src/shared", "./src/client/" })
		expect(runtime):toEqual({ "src/shared/util.luau", "./src/client/main.client.luau" })
		expect(other):toEqual({
			"src/shared/util.verify.luau",
			"src/sharedness.luau",
			"tools/check.luau",
			"packages/src/shared/x.luau",
		})

		local lock = { url = "https://example.test/types.d.luau", sha256 = "digest:good", path = "types.d.luau" }
		local disk: { [string]: string } = {}
		local fetched = 0
		local served: string? = "good"
		local host: Policy.DefinitionsHost = {
			exists = function(path: string): boolean
				return disk[path] ~= nil
			end,
			read = function(path: string): string
				return disk[path]
			end,
			sha256 = function(bytes: string): string
				return "digest:" .. bytes
			end,
			fetch = function(_: string, path: string): boolean
				fetched += 1
				if served then
					disk[path] = served
				end
				return served ~= nil
			end,
		}
		expect(Policy.definitions(lock, host)):toBe("types.d.luau")
		expect(Policy.definitions(lock, host)):toBe("types.d.luau")
		expect(fetched):toBe(1)
		disk["types.d.luau"] = "stale"
		served = "tampered"
		local path, tampered = Policy.definitions(lock, host)
		expect(path):toBe(nil)
		expect(tampered):toBe("types.d.luau has sha256 digest:tampered and the lock expects digest:good")
		disk["types.d.luau"] = nil
		served = nil
		local _, offline = Policy.definitions(lock, host)
		expect(offline):toBe("could not fetch https://example.test/types.d.luau to types.d.luau")
		disk["primary/types.d.luau"] = "good"
		local fallbackHost: Policy.DefinitionsHost = {
			exists = host.exists,
			read = host.read,
			sha256 = host.sha256,
			fetch = host.fetch,
			fallback = function(): string?
				return "primary/types.d.luau"
			end,
			write = function(path: string, bytes: string)
				disk[path] = bytes
			end,
		}
		local reused, reuseProblem = Policy.definitions(lock, fallbackHost)
		expect(reused):toBe("types.d.luau")
		expect(reuseProblem):toBe(nil)
		expect(disk["types.d.luau"]):toBe("good")
		expect(fetched):toBe(3)
		disk["types.d.luau"] = nil
		disk["primary/types.d.luau"] = "stale"
		local _, badFallback = Policy.definitions(lock, fallbackHost)
		expect(badFallback):toBe("could not fetch https://example.test/types.d.luau to types.d.luau")
		expect(fetched):toBe(4)
	end)
	test.it("reports a package the lock resolves at two revisions", function()
		local lock = [[
return { packages = {
	["compose@v0.8.12"] = { name = "compose" },
	["facet@v0.22.23"] = { name = "facet", dependencies = { compose = "compose@v0.8.11" } },
	["compose@v0.8.11"] = { name = "compose" },
	["play@v1.0.0"] = { name = "play" },
} }
]]
		expect(Policy.duplicates(lock)):toEqual({
			"pkg.lock.luau: compose resolves at v0.8.11 and v0.8.12; pin compose to the revision its dependent declares",
		})
		expect(Policy.duplicates((lock:gsub('%["compose@v0%.8%.11"%][^\n]+\n', "")))):toEqual({})
	end)
end
