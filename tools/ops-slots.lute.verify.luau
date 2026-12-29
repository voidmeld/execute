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
			local entered: { string }, waiting: { [string]: boolean }, tickets: { [string]: string }, problems: { string } =
				{}, {}, {}, {}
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
			local probes: { { prio: boolean, name: string, slot: number? } } =
				{ { prio = true, name = "priority", slot = 1 }, { prio = false, name = "any", slot = nil } }
			for _, case in probes do
				Slots.withRun(root, case.prio, 3, function(reserve)
					local ticket = reserve(case.name, case.slot)
					expect(ticket:match("^slot%-%d+")):toBe("slot-1")
					Slots.release(root, ticket)
					return true
				end, nil, immediate)
			end
			expect(entered):toEqual({})
			Slots.release(root, held[2])
			settle(function()
				return #entered > 0 or #problems > 0
			end)
			expect({ entered, tickets.early:match("^slot%-%d+") }):toEqual({ { "early" }, "slot-3" })
			Slots.release(root, held[1])
			settle(function()
				return #entered > 1 or #problems > 0
			end)
			expect({ problems, entered, tickets.late:match("^slot%-%d+") }):toEqual({
				{},
				{ "early", "late" },
				"slot-2",
			})
			Slots.release(root, tickets.early)
			Slots.release(root, tickets.late)
		end
	)

	inDirectory("isolates channels, acquires all slots safely and avoids priority deadlock", "slot-ops", function(root)
		local pid = require("@std/process").pid()
		local function id(p: number): string?
			return if p == pid then "live" else nil
		end
		local function fastWait()
			task.wait(0.005)
		end
		local inV, synced, activeA, peakA, done = false, false, 0, 0, 0
		for i, ch in { "audio", "audio", "visual" } do
			task.spawn(function()
				Slots.withChannel(root, ch, 1, false, function()
					if ch == "visual" then
						inV = true
						while not synced do
							fastWait()
						end
					else
						activeA, peakA = activeA + 1, math.max(peakA, activeA + 1)
						if i == 1 then
							while not inV do
								fastWait()
							end
							synced = true
							task.wait(0.02)
						end
						activeA -= 1
					end
					return true
				end, nil, id, fastWait)
				done += 1
			end)
		end
		while done < 3 do
			fastWait()
		end
		local bad = function(): boolean
			error("fail", 0)
		end
		expect({
			synced and peakA == 1,
			(pcall(Slots.withChannel, root, "bad/name", 1, false, bad, nil, id, fastWait)),
			(pcall(Slots.withChannel, root, "audio", 1, false, bad, nil, id, fastWait)),
			Slots.withChannel(root, "audio", 1, false, require("./test-double").returns("ok"), nil, id, fastWait),
		}):toEqual({ true, false, false, "ok" })
		local allRoot, order: { string }, waiting, finished = root .. "/all", {}, false, 0
		local held = Slots.withRun(allRoot, false, 2, function(r)
			return r("hold", 2)
		end, id)
		local ok, err = pcall(Slots.withAll, allRoot, 2, false, bad, "abort", id, function(_s: number): ()
			error("aborted", 0)
		end)
		expect({ ok or err, #fs.listDirectory(allRoot .. "/slot-1") }):toEqual({ "aborted", 0 })
		local function runAll(prio: boolean, tag: string, w: (number) -> ())
			task.spawn(function()
				Slots.withAll(allRoot, 2, prio, function()
					table.insert(order, tag)
					return true
				end, tag, id, w)
				finished += 1
			end)
		end
		runAll(false, "ord", function()
			waiting = true
			fastWait()
		end)
		while not waiting do
			fastWait()
		end
		runAll(true, "prio", fastWait)
		task.wait(0.03)
		Slots.release(allRoot, held)
		while finished < 2 do
			fastWait()
		end
		local left = #fs.listDirectory(allRoot .. "/slot-1") + #fs.listDirectory(allRoot .. "/slot-2")
		expect({ table.concat(order, ","), left }):toEqual({ "ord,prio", 0 })
	end)
end)
