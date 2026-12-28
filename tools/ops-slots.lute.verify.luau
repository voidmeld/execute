--!strict
local spec = require("./spec")
local Slots = require("./lib/ops-slots")
local fs = require("@std/fs")
local task = require("@std/task")

return spec(function(_, expect, _, inDirectory)
	inDirectory(
		"keeps slot 1 free while four range workers enter a five-slot pool together",
		"slot-range",
		function(root)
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
			expect(problems):toEqual({})
			local slots: { string } = {}
			for _, ticket in tickets do
				table.insert(slots, (assert(ticket:match("^(slot%-%d+)/"))))
			end
			table.sort(slots)
			expect(slots):toEqual({ "slot-2", "slot-3", "slot-4", "slot-5" })
			expect(fs.exists(root .. "/slot-1") and #fs.listDirectory(root .. "/slot-1") > 0):toBe(false)
			for _, ticket in tickets do
				Slots.release(root, ticket)
			end
		end
	)

	inDirectory(
		"lets a later request take a free slot outside a waiting range and keeps range order",
		"slot-range-order",
		function(root)
			local rounds = 0
			local function bounded(seconds: number)
				rounds += 1
				assert(rounds < 2000, "slot range order did not settle")
				task.wait(math.min(seconds, 0.01))
			end
			local function settle(done: () -> boolean)
				while not done() do
					bounded(0.01)
				end
			end
			local function immediate(_seconds: number): ()
				error("waited although slot 1 was free")
			end
			local held: { string } = {}
			Slots.withRun(root, false, 3, function(reserve)
				held = { reserve("hold", 2), reserve("hold", 3) }
				return true
			end, nil, immediate)
			local entered: { string } = {}
			local waiting: { [string]: boolean } = {}
			local tickets: { [string]: string } = {}
			local problems: { string } = {}
			local function ranged(name: string)
				task.spawn(function()
					local ok, problem = pcall(
						Slots.withRun,
						root,
						false,
						3,
						function(reserve)
							tickets[name] = reserve(name, 2, 3)
							table.insert(entered, name)
							return true
						end,
						nil,
						function(seconds: number)
							waiting[name] = true
							bounded(seconds)
						end
					)
					if not ok then
						table.insert(problems, tostring(problem))
					end
				end)
				settle(function()
					return waiting[name] == true or #problems > 0
				end)
			end
			ranged("early")
			ranged("late")
			Slots.withRun(root, true, 3, function(reserve)
				local ticket = reserve("priority", 1)
				expect(ticket:match("^slot%-%d+")):toBe("slot-1")
				Slots.release(root, ticket)
				return true
			end, nil, immediate)
			Slots.withRun(root, false, 3, function(reserve)
				local ticket = reserve("any")
				expect(ticket:match("^slot%-%d+")):toBe("slot-1")
				Slots.release(root, ticket)
				return true
			end, nil, immediate)
			expect(entered):toEqual({})
			Slots.release(root, held[2])
			settle(function()
				return #entered > 0 or #problems > 0
			end)
			expect(entered):toEqual({ "early" })
			expect(tickets.early:match("^slot%-%d+")):toBe("slot-3")
			Slots.release(root, held[1])
			settle(function()
				return #entered > 1 or #problems > 0
			end)
			expect(problems):toEqual({})
			expect(entered):toEqual({ "early", "late" })
			expect(tickets.late:match("^slot%-%d+")):toBe("slot-2")
			Slots.release(root, tickets.early)
			Slots.release(root, tickets.late)
		end
	)
end)
