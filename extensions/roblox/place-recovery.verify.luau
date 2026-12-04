--!strict
local Plan = require("./place-plan")
local Recovery = require("./place-recovery")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.it("binds the surviving observation to the pending attempt before inspecting the destination", function()
		local reads = 0
		local attempt = {
			pending = "p",
			record = "r",
			observation = "o",
			bytes = "original",
			universeId = "1",
			placeId = "2",
			root = true,
		}
		local host: Recovery.Host = {
			read = function(path)
				return if path == "o" then "original" else nil
			end,
			modified = function(path)
				return if path == "p" then 1 else nil
			end,
			key = function()
				return "key"
			end,
			readPlace = function()
				reads += 1
				return { path = "universes/1/places/2", root = true, updateTime = "1970-01-01T00:00:01Z" }
			end,
		}
		local facts = assert(Recovery.inspect(attempt, host))
		test.expect(facts.reconciliation.placeChangedSinceAttempt):toBe(true)
		attempt.bytes = "different"
		local _, problem = Recovery.inspect(attempt, host)
		test.expect(problem):toBe("immutable_binding")
		test.expect(reads):toBe(1)
	end)
	test.it("keeps the previous pointer when a revision write fails verification", function()
		local records: { [string]: string } = { active = "previous", revision = "previous" }
		local result = Plan.update({
			read = function(path): string?
				return records[path]
			end,
			write = function() end,
		}, "active", "revision", "previous", "updated")
		test.expect(result):toBe("candidate_source_incomplete")
		test.expect(records.active):toBe("previous")
	end)
	test.it("prefetches the full manifest and reports the first missing frozen input", function()
		local paths = {}
		local files, issue = Plan.freeze(
			{ { path = "known", missing = "first" }, { path = "absent", missing = "second" } },
			function(names)
				paths = names
			end,
			function(path)
				return if path == "known" then "digest" else nil
			end
		)
		test.expect(files):toBe(nil)
		test.expect(issue):toBe("second")
		test.expect(table.concat(paths, ",")):toBe("known,absent")
	end)
end
