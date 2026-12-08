--!strict

local ConfigSource = require("./config-source")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("config source", function()
		test.it("reads repository aliases from the config and reads each file once", function()
			local reads: { [string]: number } = {}
			local files: { [string]: string } = {
				[".config.luau"] = 'return { luau = { aliases = { src = "source", home = "~/tools" } } }',
				["source/a.luau"] = "return 1",
			}
			local source = ConfigSource.new(function(path: string): string?
				reads[path] = (reads[path] or 0) + 1
				return files[path]
			end)
			test.expect(source.aliases):toEqual({ src = "source" })
			test.expect(source.read("source/a.luau")):toBe("return 1")
			test.expect(source.read("source/a.luau")):toBe("return 1")
			test.expect(source.read("source/gone.luau")):toBeNil()
			test.expect(source.read("source/gone.luau")):toBeNil()
			test.expect(reads):toEqual({ [".config.luau"] = 1, ["source/a.luau"] = 1, ["source/gone.luau"] = 1 })
			test.expect(ConfigSource.aliases("return {}")):toEqual({})
		end)
	end)
end
