--!strict
local Progress = require("./place-progress")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.it("preserves earlier receipt bindings and keeps partial progress resumable", function()
		local plan: Progress.Progress<string> = { uploads = {}, transactions = { first = "a" } }
		test.expect(Progress.record(plan, false, nil, nil, false)):toBe(false)
		test.expect(plan.phase):toBe(nil)
		test.expect(Progress.record(plan, false, { "first" }, { second = "b" }, true)):toBe(true)
		test.expect(plan.phase):toBe("held")
		test.expect(Progress.incomplete(plan, 2)):toBe(true)
		test.expect(assert(plan.transactions).first):toBe("a")
		test.expect(assert(plan.transactions).second):toBe("b")
		test.expect(Progress.record(plan, true, { "first", "second" }, nil, false)):toBe(true)
		test.expect(plan.phase):toBe("published")
		test.expect(Progress.incomplete(plan, 2)):toBe(false)
	end)
	test.it("persists the publication before verification and again after observing a refusal", function()
		local calls = {}
		local ok = Progress.checkpoint(function()
			table.insert(calls, "save")
		end, function()
			table.insert(calls, "verify")
			return false
		end, function(result)
			table.insert(calls, tostring(result))
		end)
		test.expect(ok):toBe(false)
		test.expect(table.concat(calls, ",")):toBe("save,verify,false,save")
	end)
end
