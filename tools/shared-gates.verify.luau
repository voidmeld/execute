--!strict
local Ops = require("./lib/ops-util")
local spec = require("./spec")
local check = require("./lib/yardsticks-host")
local gate = require("./lib/research-gate")
local Double = require("./test-double")
return spec(function(it, expect)
	it("joins workers in input order and drains pending tasks after a failure", function()
		local pending: { () -> () } = {}
		local function spawn(job: () -> ())
			table.insert(pending, job)
		end
		local function wait()
			local job = assert(table.remove(pending))
			job()
		end
		local function run(fail: boolean)
			return Ops.parallelRun({ 1, 2, 3 }, function(n: number)
				assert(not fail or n ~= 2, "worker failed")
				return n * 2
			end, spawn, wait)
		end
		expect(run(false)):toEqual({ 2, 4, 6 })
		local ok, problem = pcall(run, true)
		expect(ok):toBe(false)
		expect(tostring(problem)):toContain("worker failed")
		expect(#pending):toBe(0)
	end)
	it("checks duplicate anchors, codes and exclusive plain coverage", function()
		local files = {
			["ACCEPTANCE.md"] = "|A-1|one|a|b|pass|\n|A-2|two|a|b|fail|",
			["YARDSTICKS.md"] = "Shelf: `reference`\n|guide.md#title-1|A-1|\n|M-2|A-1|\n|Just has to work|A-2|",
			["../reference/guide.md"] = "# Title\n# Title",
			["../reference/acceptance-matrix.md"] = "|**M-2**|one|two|",
		}
		local config: check.Config = { shelfRoot = Double.returns("../reference") }
		local read = Double.store(files).read
		expect(check(read, config)):toEqual({})
		files["../reference/guide.md"] = "# Title"
		files["YARDSTICKS.md"] ..= "\n|Just has to work|A-1 A-3|"
		expect(#check(read, config)):toBe(3)
	end)
	it("checks research documents and runs a clean clone only after fast checks pass", function()
		local calls: { string } = {}
		local host: gate.Host = {
			run = function(argv: { string })
				table.insert(calls, table.concat(argv, " "))
				return { exitcode = 0, stdout = if argv[1] == "git" then "gate.luau\0" else "", stderr = "" }
			end,
			read = Double.returns("[observed] Summary"),
			cleanClone = Double.returns({ "clone failed" }),
		}
		local config: gate.Config = {
			tools = "execute/tools",
			surface = { notes = { "Summary" } },
			evidence = { notes = { "observed" } },
			cloneCommand = { "check" },
		}
		expect(gate(config, host, true)):toEqual({})
		expect(#calls):toBe(9)
		expect(gate(config, host)):toEqual({ "clone failed" })
		assert(config.evidence).notes = { "estimated" }
		assert(config.surface).notes = { "absent" }
		expect(gate(config, host)[1]):toContain("absent")
		assert(config.surface).notes = { "Summary" }
		expect(gate(config, host)[1]):toContain("estimated")
	end)
end)
