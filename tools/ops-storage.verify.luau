--!strict
local fs = require("@std/fs")
local spec = require("./spec")
local Slots = require("./lib/ops-slots")
local Retention = require("./lib/ops-retention")

return spec(function(_, expect, describe, inDirectory)
	describe("shared machine resources", function()
		inDirectory(
			"recovers a stale owner and gives a waiting priority run the next slot",
			"check-slots",
			function(root)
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
						expect(waits):toBe(1)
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
			end
		)
	end)
	describe("waiting order", function()
		inDirectory(
			"serves waiting reservations in arrival order and lets priority pass ordinary waiters",
			"slot-order",
			function(root)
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
						expect(waits):toBe(1)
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
						expect(held):toBe(1)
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
				expect(left):toEqual({ "000000000005" })
			end
		)
	end)
	describe("release journal retention", function()
		inDirectory(
			"counts dry-run bytes, protects pins and ambiguous siblings, and prunes proven older versions",
			"retention",
			function(root)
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
				expect(Retention.run(root, policy, true)):toEqual({ files = 2, bytes = 6 })
				expect(fs.exists(root .. "/receipts/1.proof")):toBeTruthy()
				expect(Retention.run(root, policy, false, "6")):toEqual({ files = 2, bytes = 6 })
				expect(fs.exists(root .. "/receipts/1.proof")):toBeFalsy()
				expect(fs.exists(root .. "/receipts/2.payload")):toBeTruthy()
				expect(Retention.run(root, policy, true)):toEqual({ files = 0, bytes = 0 })
			end
		)
	end)
end)
