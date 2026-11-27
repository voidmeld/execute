--!strict
local fs = require("@std/fs")
local task = require("@std/task")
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
				local events: { string } = {}
				local errors: { string } = {}
				local done = 0
				local function start(priority: boolean, name: string)
					task.spawn(function()
						local ok, err = pcall(function()
							Slots.withRun(root, priority, 1, function(reserve)
								local ticket = reserve(name)
								Slots.adopt(root, ticket)
								table.insert(events, name)
								Slots.release(root, ticket)
								return true
							end)
						end)
						if not ok then
							table.insert(errors, tostring(err))
						end
						done += 1
					end)
				end
				Slots.withRun(root, false, 1, function(reserve)
					local ticket = reserve("held")
					start(false, "helper")
					start(true, "release")
					task.wait(0.15)
					test.expect(#events):toBe(0)
					Slots.release(root, ticket)
					return true
				end)
				local deadline = os.clock() + 10
				while done < 2 and os.clock() < deadline do
					task.wait(0.05)
				end
				test.expect(errors):toEqual({})
				test.expect(events):toEqual({ "release", "helper" })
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
