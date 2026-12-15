--!strict
local fs = require("@std/fs")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Slots = require("./lib/ops-slots")
local Retention = require("./lib/ops-retention")
local task = require("@std/task")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("shared machine resources", function()
		test.it("recovers a stale owner and gives a waiting priority run the next slot", function()
			Temporary.run(Temporary.root(), "check-slots", function(root)
				fs.createDirectory(root .. "/slot-1")
				fs.writeStringToFile(root .. "/slot-1/1.gone.worker", "")
				local waits = 0
				local holds = root .. "/priority"
				fs.createDirectory(holds)
				local request = holds .. "/1.alive"
				fs.writeStringToFile(request, "")
				local function identity(pid: number): string?
					return if pid == 1 then "alive" else "worker"
				end
				Slots.withRun(root, true, 1, function(reserve)
					local ticket = reserve("release")
					Slots.adopt(root, ticket, identity)
					Slots.release(root, ticket)
					return true
				end, identity)
				Slots.withRun(
					root,
					false,
					1,
					function(reserve)
						local ticket = reserve("helper")
						test.expect(waits):toBe(1)
						Slots.release(root, ticket)
						return true
					end,
					identity,
					function()
						waits += 1
						assert(waits == 1, "failed to grant the free slot")
						fs.remove(request)
					end
				)
				return true
			end)
		end)
	end)
	test.describe("slot ranges", function()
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
				Slots.withRun(root, false, 5, function(reserve)
					for index = 1, 4 do
						task.spawn(function()
							local ok, problem = pcall(function()
								table.insert(tickets, reserve("worker" .. index, 2, 5))
								while #tickets < 4 do
									bounded(0.01)
								end
							end)
							if not ok then
								table.insert(problems, tostring(problem))
							end
							finished += 1
						end)
					end
					while finished < 4 do
						bounded(0.01)
					end
					return true
				end, nil, bounded)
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
	end)
	test.describe("waiting order", function()
		test.it("serves waiting reservations in arrival order and lets priority pass ordinary waiters", function()
			Temporary.run(Temporary.root(), "slot-order", function(root)
				local function identity(pid: number): string?
					return if pid == 7 then "earlier" else "worker"
				end
				local queue = root .. "/queue"
				local function wait(place: string, class: string): string
					fs.createDirectory(queue .. "/" .. place, { makeParents = true })
					fs.writeStringToFile(queue .. "/" .. place .. "/7.earlier." .. class, "")
					return queue .. "/" .. place
				end
				local earlier = wait("000000000001", "o")
				local waits = 0
				Slots.withRun(
					root,
					false,
					1,
					function(reserve)
						local ticket = reserve("helper")
						test.expect(waits):toBe(1)
						Slots.release(root, ticket)
						return true
					end,
					identity,
					function()
						waits += 1
						assert(waits == 1, "waited behind a reservation that left")
						fs.removeDirectory(earlier, { recursive = true })
					end
				)
				wait("000000000005", "o")
				Slots.withRun(
					root,
					true,
					1,
					function(reserve)
						Slots.release(root, reserve("release"))
						return true
					end,
					identity,
					function()
						error("priority waited behind an ordinary reservation")
					end
				)
				local first = wait("000000000006", "p")
				local held = 0
				Slots.withRun(
					root,
					true,
					1,
					function(reserve)
						local ticket = reserve("release")
						test.expect(held):toBe(1)
						Slots.release(root, ticket)
						return true
					end,
					identity,
					function()
						held += 1
						fs.removeDirectory(first, { recursive = true })
					end
				)
				local left: { string } = {}
				for _, entry in fs.listDirectory(queue) do
					table.insert(left, entry.name)
				end
				test.expect(left):toEqual({ "000000000005" })
				return true
			end)
		end)
	end)
	test.describe("release journal retention", function()
		test.it(
			"counts dry-run bytes, protects pins and ambiguous siblings, and prunes proven older versions",
			function()
				Temporary.run(Temporary.root(), "retention", function(root)
					fs.createDirectory(root .. "/receipts")
					for _, id in { "1", "2", "3", "4", "5", "6" } do
						fs.writeStringToFile(root .. "/receipts/" .. id .. ".proof", "ok")
						fs.writeStringToFile(root .. "/receipts/" .. id .. ".payload", "data")
					end
					fs.writeStringToFile(root .. "/receipts/2.unknown", "?")
					fs.writeStringToFile(root .. "/successful", "6\n5\n")
					local policy: Retention.Policy<string> = {
						keep = 2,
						history = "successful",
						valid = function(id)
							return id:match("^%d+$") ~= nil
						end,
						legacy = function()
							error("unneeded legacy inventory")
						end,
						pinned = function()
							return { ["receipts/3.payload"] = true }
						end,
						directories = { "receipts" },
						identify = function(_, name)
							return "target", name:match("^(%d+)%.")
						end,
						targets = {
							{
								name = "target",
								current = function()
									return { ["4"] = true }
								end,
								successVersion = function(id, files)
									return if files["receipts/" .. id .. ".proof"] then tonumber(id) else nil
								end,
								terminal = function(id)
									return "ok", tonumber(id), "receipts/" .. id .. ".proof"
								end,
								resolved = function(_, path)
									return not path:find("unknown", 1, true)
								end,
							},
						},
					}
					test.expect(Retention.run(root, policy, true)):toEqual({ files = 2, bytes = 6 })
					test.expect(fs.exists(root .. "/receipts/1.proof")):toBeTruthy()
					test.expect(Retention.run(root, policy, false, "6")):toEqual({ files = 2, bytes = 6 })
					test.expect(fs.exists(root .. "/receipts/1.proof")):toBeFalsy()
					test.expect(fs.exists(root .. "/receipts/2.payload")):toBeTruthy()
					test.expect(Retention.run(root, policy, true)):toEqual({ files = 0, bytes = 0 })
					return true
				end)
			end
		)
	end)
end
