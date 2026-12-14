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
end
