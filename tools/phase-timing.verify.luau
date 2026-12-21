--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local PhaseTiming = require("./lib/phase-timing")

local function fixture(): (PhaseTiming.Timer, { string }, (seconds: number) -> ())
	local now = 50
	local logs: { string } = {}
	local timer = PhaseTiming.new({
		clock = function(): number
			return now
		end,
		log = function(line: string)
			table.insert(logs, line)
		end,
	})
	return timer, logs, function(seconds: number)
		now += seconds
	end
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("phase timing", function()
		it("times a phase with the injected clock, logs it and returns the work's values", function()
			local timer, logs, advance = fixture()
			local first, second = timer.run("build", function(): (string, number)
				advance(1.24)
				return "built", 2
			end)
			expect(first):toBe("built")
			expect(second):toBe(2)
			expect(logs):toEqual({ "phase build started", "phase build passed in 1.2s" })
			local rows = timer.rows()
			expect(#rows):toBe(1)
			expect(rows[1].name):toBe("build")
			expect(rows[1].ok):toBe(true)
			expect(math.abs(rows[1].seconds - 1.24) < 1e-9):toBe(true)
			expect((pcall(function()
				table.insert(rows, { name = "extra", seconds = 1, ok = true })
			end))):toBe(false)
			expect((pcall(function()
				rows[1].seconds = 0
			end))):toBe(false)
			expect(#timer.rows()):toBe(1)
			expect(math.abs(timer.rows()[1].seconds - 1.24) < 1e-9):toBe(true)
		end)

		it("records a failed phase and rethrows its error unchanged", function()
			local timer, logs, advance = fixture()
			local problem = { reason = "checks_failed" }
			local ok, thrown = pcall(timer.run, "checks", function()
				advance(3)
				error(problem, 0)
			end)
			expect(ok):toBe(false)
			expect(thrown):toBe(problem)
			expect(logs):toEqual({ "phase checks started", "phase checks failed in 3.0s" })
			expect(timer.rows()):toEqual({ { name = "checks", seconds = 3, ok = false } })
		end)

		it("accepts phases measured elsewhere and reports the total and the first slowest", function()
			local timer, logs = fixture()
			expect(timer.slowest()):toBeNil()
			expect(timer.total()):toBe(0)
			expect(timer.summary()):toBe("no phases timed\n")
			timer.mark("publish", 4, true)
			timer.mark("smoke", 4, false)
			timer.mark("rewound", -2, true)
			expect(logs):toEqual({
				"phase publish passed in 4.0s",
				"phase smoke failed in 4.0s",
				"phase rewound passed in 0.0s",
			})
			expect(timer.total()):toBe(8)
			expect(assert(timer.slowest()).name):toBe("publish")
			expect(pcall(timer.mark, "", 1, true)):toBe(false)
			expect(pcall(timer.mark, "endless", math.huge, true)):toBe(false)
			local quiet = PhaseTiming.new({
				clock = function(): number
					return 0
				end,
			})
			quiet.mark("build", 1, true)
			expect(quiet.total()):toBe(1)
		end)

		it("summarizes each phase with aligned seconds, its share and the slowest and failed marks", function()
			local timer = fixture()
			timer.mark("build", 1.25, true)
			timer.mark("scenario proof", 10.5, true)
			timer.mark("publish", 0.25, false)
			expect(timer.summary()):toBe(table.concat({
				"phase           seconds  share",
				"build              1.2s    10%",
				"scenario proof    10.5s    88%  slowest",
				"publish            0.2s     2%  failed",
				"total             12.0s   100%",
				"",
			}, "\n"))
			expect(PhaseTiming.seconds(0.06)):toBe("0.1s")
			expect(PhaseTiming.share(1, 8)):toBe("13%")
			expect(PhaseTiming.share(1, 0)):toBe("0%")
			expect(PhaseTiming.format({ { name = "idle", seconds = 0, ok = true } })):toBe(table.concat({
				"phase  seconds  share",
				"idle      0.0s     0%  slowest",
				"total     0.0s     0%",
				"",
			}, "\n"))
		end)
	end)
end
