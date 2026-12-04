--!strict
local Check = require("./lib/checkout-check")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")
return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("checkout check results", function()
		it("joins an owned check and detects a changed checkout after success", function()
			local record: Check.Record = {
				state = "running",
				source = "aa",
				tree = "bb",
				root = "/workspace",
				owner = 12,
				checkout = "cc",
				last = "",
				log = "",
				exitcode = nil,
			}
			local reader: Check.Reader = {
				read = function()
					return Check.encode(record)
				end,
				alive = function(pid)
					return pid == 12
				end,
				wait = function()
					record.state = "done"
					record.exitcode = 0
					record.last = "complete"
				end,
				checkout = function()
					return "cc"
				end,
				passLine = "complete",
			}
			expect(Check.join(reader, "receipt", record)):toEqual(record)
			reader.checkout = function()
				return "dd"
			end
			expect(Check.join(reader, "receipt", record) == nil):toBe(true)
			record.exitcode = 1
			expect(Check.join(reader, "receipt", record)):toEqual(record)
		end)
		it("records running before invoking the check and returns a failed command's log", function()
			local states: { string } = {}
			local stopped: { boolean } = {}
			local runner = Check.start({
				owner = 12,
				label = "check",
				passLine = "passed",
				ready = function()
					return { source = "aa", tree = "bb", root = "/checkout" }
				end,
				busy = function()
					return false
				end,
				spawn = function(work)
					work()
				end,
				checkout = function()
					return "cc"
				end,
				write = function(record)
					table.insert(states, record.state)
				end,
				run = function()
					return 1, "failed", "failure.log"
				end,
				wait = function()
					error("unexpected wait")
				end,
				finish = function(stop)
					table.insert(stopped, stop)
				end,
				log = function() end,
			})
			expect(states):toEqual({ "running", "done" })
			expect(runner.failure()):toBe("failure.log")
			runner.settle()
			expect(stopped):toEqual({ false })
		end)
	end)
end
