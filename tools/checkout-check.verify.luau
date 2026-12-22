--!strict
local Runner = require("./lib/check-runner")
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
		it("runs again instead of joining a result that an earlier release recorded", function()
			local record: Check.Record = {
				state = "done",
				source = "aa",
				tree = "bb",
				root = "/workspace",
				owner = 12,
				checkout = "cc",
				last = "",
				log = "",
				exitcode = 0,
			}
			local bytes = "done\naa\nbb\n/workspace\n12\ncc\n0\n\n\nrecorded\n"
			local reader: Check.Reader = {
				read = function()
					return bytes
				end,
				alive = function()
					return false
				end,
				wait = function()
					error("a complete old record needs no wait")
				end,
				checkout = function()
					return "cc"
				end,
				passLine = "",
			}
			expect(Check.join(reader, "receipt", record)):toBeNil()
			bytes = Check.encode(record)
			expect(Check.join(reader, "receipt", record)):toEqual(record)
		end)
		it("retries a release check once at high failure load and preserves a real failing case", function()
			local lines: { string } = {}
			local calls, probes, alone = 0, 0, false
			local detail = "timed out"
			local worker: Check.Worker = {
				owner = 12,
				label = "extended",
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
				write = function() end,
				wait = function()
					error("unexpected wait")
				end,
				finish = function() end,
				log = function(line)
					table.insert(lines, line)
				end,
				load = function()
					probes += 1
					return { average = if probes == 1 then 3 else 18, cores = 12 }
				end,
				alone = function(work)
					alone = true
					local result = work()
					alone = false
					return result
				end,
				run = function()
					calls += 1
					if alone then
						return 0, "passed", "retry.log"
					end
					return 1, "timed out", "first.log"
				end,
				diagnostics = function()
					return detail
				end,
			}
			expect(Check.start(worker).failure()):toBeNil()
			expect(calls):toBe(2)
			expect(table.concat(lines, "\n")):toContain("start: load 3.00 on 12 cores")
			expect(table.concat(lines, "\n")):toContain("failure: load 18.00 on 12 cores")
			detail = "case story::walk: failed assertion\ntimed out"
			expect(Check.start(worker).failure()):toBe("first.log")
			expect(calls):toBe(3)
		end)
		it("does not retry mixed diagnostics or idle timeouts and stops after one failed retry", function()
			local function attempts(load: number, diagnostic: string, timedOut: boolean): number
				local count = 0
				local result = Runner.run({
					label = "analysis",
					log = function() end,
					load = function()
						return { average = load, cores = 4 }
					end,
					run = function()
						count += 1
						return { exitcode = 1, stdout = diagnostic, stderr = "", timedOut = timedOut }
					end,
				})
				expect(result.exitcode):toBe(if timedOut then 124 else 1)
				return count
			end
			expect(attempts(4, "", true)):toBe(1)
			expect(attempts(9, "case spec::real: failed bad output", true)):toBe(1)
			expect(attempts(9, "TypeError: Code is too complex to typecheck\nTypeError: expected number", false)):toBe(
				1
			)
			expect(attempts(9, "TypeError: Typechecking exceeded the time limit", false)):toBe(2)
			expect(attempts(9, "", true)):toBe(2)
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
