--!strict
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local Slots = require("./lib/ops-slots")
local fs = require("@std/fs")
local task = require("@std/task")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.it("keeps slot 1 free while four range workers enter a five-slot pool together", function()
		Temporary.run(Temporary.root(), "slot-range", function(root)
			local tickets: { string } = {}
			local problems: { string } = {}
			local finished, rounds = 0, 0
			local function bounded(seconds: number)
				rounds += 1
				assert(rounds < 2000, "range workers did not all enter")
				task.wait(math.min(seconds, 0.01))
			end
			for index = 1, 4 do
				task.spawn(function()
					local ok, problem = pcall(Slots.withRun, root, false, 5, function(reserve)
						table.insert(tickets, reserve("worker" .. index, 2, 5))
						while #tickets < 4 do
							bounded(0.01)
						end
						return true
					end, nil, bounded)
					if not ok then
						table.insert(problems, tostring(problem))
					end
					finished += 1
				end)
			end
			while finished < 4 do
				bounded(0.01)
			end
			test.expect(problems):toEqual({})
			local slots: { string } = {}
			for _, ticket in tickets do
				table.insert(slots, (assert(ticket:match("^(slot%-%d+)/"))))
			end
			table.sort(slots)
			test.expect(slots):toEqual({ "slot-2", "slot-3", "slot-4", "slot-5" })
			test.expect(fs.exists(root .. "/slot-1") and #fs.listDirectory(root .. "/slot-1") > 0):toBe(false)
			for _, ticket in tickets do
				Slots.release(root, ticket)
			end
			return true
		end)
	end)
end
