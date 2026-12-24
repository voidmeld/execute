--!strict

local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Tools = require("./tool-binaries")

local HOME = "/Users/test user"
local ROOT = HOME .. "/.rokit/tool-storage/"
local PINS = '[tools]\nlute = "luau-lang/lute@1.0.1-nightly.20261120"\nrojo = "rojo-rbx/rojo@7.8.1"'
local GIT = "/Applications/Xcode.app/Contents/Developer/usr/bin/git"

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("tool binaries", function()
		test.it("selects the exact pinned binaries and Xcode Git on macOS", function()
			local bins = Tools.resolve(true, HOME, PINS, function()
				return true
			end)
			expect(bins.lute):toBe(ROOT .. "luau-lang/lute/1.0.1-nightly.20261120/lute")
			expect(bins.rojo):toBe(ROOT .. "rojo-rbx/rojo/7.8.1/rojo")
			expect(bins.git):toBe(GIT)
		end)

		test.it("falls back independently when candidates are unavailable", function()
			local bins = Tools.resolve(true, HOME, PINS, function(path)
				return path == GIT
			end)
			expect(bins):toEqual({ git = GIT, lute = "lute", rojo = "rojo" })
			expect(Tools.resolve(true, nil, PINS, function()
				return false
			end)):toEqual({ git = "git", lute = "lute", rojo = "rojo" })
		end)

		test.it("leaves PATH alone outside macOS", function()
			local bins = Tools.resolve(false, HOME, PINS, function()
				error("unexpected probe")
			end)
			expect(bins):toEqual({ git = "git", lute = "lute", rojo = "rojo" })
		end)

		test.it("ignores untrusted paths, unrelated packages and unpinned tools", function()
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
end
