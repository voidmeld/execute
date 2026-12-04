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
	end)
end
