--!strict
local Double = require("../../tools/test-double")

local spec = require("../../tools/spec")
local Tools = require("./tool-binaries")

local HOME = "/Users/test user"
local ROOT = HOME .. "/.rokit/tool-storage/"
local PINS = '[tools]\nlute = "luau-lang/lute@1.0.1-nightly.20261120"\nrojo = "rojo-rbx/rojo@7.8.1"'
local GIT = "/Applications/Xcode.app/Contents/Developer/usr/bin/git"

return spec(function(it, expect, describe)
	describe("tool binaries", function()
		it("selects the exact pinned binaries and Xcode Git on macOS", function()
			local bins = Tools.resolve(true, HOME, PINS, Double.returns(true))
			expect(bins.lute):toBe(ROOT .. "luau-lang/lute/1.0.1-nightly.20261120/lute")
			expect(bins.rojo):toBe(ROOT .. "rojo-rbx/rojo/7.8.1/rojo")
			expect(bins.git):toBe(GIT)
		end)

		it("falls back independently when candidates are unavailable", function()
			local bins = Tools.resolve(true, HOME, PINS, function(path)
				return path == GIT
			end)
			expect(bins):toEqual({ git = GIT, lute = "lute", rojo = "rojo" })
			local homeless = Tools.resolve(true, nil, PINS, Double.returns(false))
			expect(homeless):toEqual({ git = "git", lute = "lute", rojo = "rojo" })
		end)

		it("leaves PATH alone outside macOS", function()
			local bins = Tools.resolve(false, HOME, PINS, Double.fail("unexpected probe"))
			expect(bins):toEqual({ git = "git", lute = "lute", rojo = "rojo" })
		end)

		it("ignores untrusted paths, unrelated packages and unpinned tools", function()
			for _, pins in
				{
					"",
					'[tools]\nlute = "luau-lang/lute@../../bin"',
					'[tools]\nrojo = "other/rojo@7.8.1"',
					"[other]\n" .. PINS:sub(9),
				}
			do
				local bins = Tools.resolve(true, HOME, pins, function(path)
					expect(path):toBe(GIT)
					return true
				end)
				expect(bins):toEqual({ git = GIT, lute = "lute", rojo = "rojo" })
			end
		end)
	end)
end)
