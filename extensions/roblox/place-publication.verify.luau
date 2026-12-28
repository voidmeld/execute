--!strict
local Double = require("../../tools/test-double")
local Publication = require("./place-publication")
local spec = require("../../tools/spec")

return spec(function(it, expect, describe)
	describe("one place publication", function()
		it("distinguishes a refused read, uncertain upload and lost final read", function()
			local request = { key = "", universeId = "1", placeId = "2", root = true, artifact = "bytes" }
			local calls = 0
			local host: Publication.Host = {
				readPlace = Double.returns(nil),
				publish = function()
					calls += 1
					return "8", {}, { status = 200, versionNumber = 8 }
				end,
				preflightRefusal = Double.returns(nil),
				validDestination = Double.returns(true),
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
end)
