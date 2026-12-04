--!strict
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")
local Place = require("./place-evidence")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	test.describe("place publication evidence", function()
		test.it("binds a prepared artifact, project and identity to the expected paths", function()
			local paths = { buildOutput = "output", projectFile = "project", identityFile = "identity" }
			local bytes = { artifact = "abc", projectBytes = "def", identityBytes = "ghi" }
			local attempt = Place.prepared(paths, bytes, function(value)
				return "sha:" .. value
			end)
			local function isDigest(value: unknown): boolean
				return type(value) == "string" and value:sub(1, 4) == "sha:"
			end
			expect(attempt.artifactBytes):toBe(3)
			expect(attempt.buildIdentitySha256):toBe("sha:ghi")
			expect(Place.matchesPrepared(attempt, paths, isDigest)):toBe(true)
			paths.buildOutput = "other"
			expect(Place.matchesPrepared(attempt, paths, isDigest)):toBe(false)
			paths.buildOutput = "output"
			attempt.artifactBytes = 0
			expect(Place.matchesPrepared(attempt, paths, isDigest)):toBe(false)
		end)
		test.it("preserves exact versions and rejects ambiguous receipts", function()
			expect(Place.version(9007199254740991)):toBe("9007199254740991")
			for _, invalid in { 0, 1.5, "01", "9007199254740992" } do
				expect(Place.version(invalid) == nil):toBe(true)
			end
			expect(Place.matchesResponse({ status = 200, versionNumber = 2 }, "2")):toBe(true)
			expect(Place.matchesResponse({ status = 200, versionNumber = 2, extra = true }, "2")):toBe(false)
		end)
		test.it("retains only identified place fields and distinguishes failed reads", function()
			local function read()
				return { path = "universes/1/places/2", root = false, extra = true }
			end
			expect((Place.readback(read, "", "1", "2", false))):toEqual({ path = Place.path("1", "2"), root = false })
			local _, mismatch = Place.readback(read, "", "1", "2", true)
			expect(mismatch):toBe("readback_identity_mismatch")
			local _, unavailable = Place.readback(function()
				error("offline")
			end, "", "1", "2", false)
			expect(unavailable):toBe("readback_unavailable")
		end)
	end)
end
