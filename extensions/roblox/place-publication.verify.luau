--!strict
local Publication = require("./place-publication")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("one place publication", function()
		it("distinguishes a refused read, uncertain upload and lost final read", function()
			local request = { key = "", universeId = "1", placeId = "2", root = true, artifact = "bytes" }
			local calls = 0
			local host: Publication.Host = {
				readPlace = function()
					return nil
				end,
				publish = function()
					calls += 1
					return "8", {}, { status = 200, versionNumber = 8 }
				end,
				preflightRefusal = function()
					return nil
				end,
				validDestination = function()
					return true
				end,
				describeFailure = tostring,
			}
			expect((Publication.run(request, host))):toBe("REFUSED")
			expect(calls):toBe(0)
			host.readPlace = function()
				return if calls == 0 then { path = "universes/1/places/2", root = true } else nil
			end
			local status, _, fields, version = Publication.run(request, host)
			expect(status):toBe("HOLD")
			expect(fields.placeVersionId):toBe("8")
			expect(version):toBe("8")
			calls = 0
			host.publish = function(): (string, unknown, unknown)
				calls += 1
				error("transport closed")
			end
			expect((Publication.run(request, host))):toBe("AMBIGUOUS")
			expect(calls):toBe(1)
		end)
	end)
end
