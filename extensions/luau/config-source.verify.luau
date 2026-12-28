--!strict

local ConfigSource = require("./config-source")
local spec = require("../../tools/spec")

return spec(function(it, expect, describe)
	describe("config source", function()
		it("reads repository aliases from the config and reads each file once", function()
			local reads: { [string]: number } = {}
			local files: { [string]: string } = {
				[".config.luau"] = 'return { luau = { aliases = { src = "source", home = "~/tools" } } }',
				["source/a.luau"] = "return 1",
			}
			local source = ConfigSource.new(function(path: string): string?
				reads[path] = (reads[path] or 0) + 1
				return files[path]
			end)
			expect(source.aliases):toEqual({ src = "source" })
			expect(source.read("source/a.luau")):toBe("return 1")
			expect(source.read("source/a.luau")):toBe("return 1")
			expect(source.read("source/gone.luau")):toBeNil()
			expect(source.read("source/gone.luau")):toBeNil()
			expect(reads):toEqual({ [".config.luau"] = 1, ["source/a.luau"] = 1, ["source/gone.luau"] = 1 })
			expect(ConfigSource.aliases("return {}")):toEqual({})
		end)
	end)
end)
