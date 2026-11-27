--!strict
local fs = require("@std/fs")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Slots = require("./lib/ops-slots")
local Retention = require("./lib/ops-retention")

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
								proof = function(id)
									return "receipts/" .. id .. ".proof"
								end,
								publication = function(id, files)
									if files["receipts/" .. id .. ".proof"] then
										return "ok", tonumber(id)
									end
									return nil, nil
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
