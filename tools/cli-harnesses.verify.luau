--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local CliHarnesses = require("./lib/cli-harnesses")

local MODELS = { heavy = "deep", medium = "mid", light = "quick" }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("cli harnesses", function()
		test.it("runs codex in the lane's worktree and writes the last message to the report", function()
			local harness = CliHarnesses.codex({
				models = MODELS,
				worktree = function(tree: string): string
					return tree .. ".real"
				end,
			})
			test.expect(harness.engine):toBe("codex")
			test.expect(harness.reportOnStdout):toBe(false)
			test.expect(harness.args("/trees/a", "/ops/reports/a.txt", "deep", nil)):toEqual({
				"exec",
				"--dangerously-bypass-approvals-and-sandbox",
				"-m",
				"deep",
				"-C",
				"/trees/a.real",
				"--output-last-message",
				"/ops/reports/a.txt",
				"-",
			})
			test.expect(harness.args("/trees/a", "/ops/reports/a.txt", "deep", "high")[5]):toBe("-c")
			test.expect(harness.args("/trees/a", "/ops/reports/a.txt", "deep", "high")[6])
				:toBe("model_reasoning_effort=high")
		end)

		test.it("runs claude headless with the report on stdout under its own engine name", function()
			local harness = CliHarnesses.claude({ models = MODELS })
			test.expect(harness.engine):toBe("claude-cli")
			test.expect(harness.command):toBe("claude")
			test.expect(harness.reportOnStdout):toBe(true)
			test.expect(harness.args("/trees/a", "/ops/reports/a.txt", "mid", "high")):toEqual({
				"-p",
				"--model",
				"mid",
				"--dangerously-skip-permissions",
				"--output-format",
				"text",
				"--effort",
				"high",
				"--add-dir",
				"/trees/a",
			})
		end)

		test.it("reads a usage limit as exhaustion and ignores ordinary failures", function()
			local harness = CliHarnesses.claude({ models = MODELS, retrySeconds = 120 })
			test.expect(harness.exhaustedUntil("Claude usage limit reached.\n", 1000)):toBe(1120)
			test.expect(harness.exhaustedUntil("error: unknown flag\n", 1000)):toBeNil()
		end)
	end)
end
