--!strict
local fs = require("@std/fs")
local spec = require("./spec")
local Antigravity = require("./lib/antigravity-harness")
local CliHarnesses = require("./lib/cli-harnesses")
local Lanes = require("./test-lanes")
local Queue = require("./lib/lane-operations")
local MODELS = { heavy = "deep", medium = "mid", light = "quick" }
local function arguments(harness: Queue.Harness, model: string, effort: string?): { string }
	return harness.args("/trees/a", "/ops/reports/a.txt", model, effort)
end
return spec(function(it, expect, describe, inDirectory)
	describe("cli harnesses", function()
		it("runs codex in the lane's worktree and writes the last message beside the report", function()
			local harness = CliHarnesses.codex({
				models = MODELS,
				worktree = function(tree: string): string
					return tree .. ".real"
				end,
			})
			expect(harness.engine):toBe("codex")
			expect(harness.reportOnStdout):toBe(false)
			expect(arguments(harness, "deep")):toEqual({
				"exec",
				"--dangerously-bypass-approvals-and-sandbox",
				"-m",
				"deep",
				"-C",
				"/trees/a.real",
				"--output-last-message",
				"/ops/reports/a.last-message",
				"-",
			})
			local effortful = arguments(harness, "deep", "high")
			expect(effortful[5]):toBe("-c")
			expect(effortful[6]):toBe("model_reasoning_effort=high")
		end)
		inDirectory(
			"identifies missing and incomplete Codex reports at exit while preserving the evidence",
			"codex-reports",
			function(repo)
				local lane = Lanes.open(repo, 1)
				local reports = lane.root .. "/reports/"
				local valid =
					"Verdict: ready\nCommits: none\nChecks: none\nFrames: none\nUnproven: none\nNext: review\n"
				lane.put("reports/incomplete.txt", "Verdict: ready\n")
				lane.put("reports/complete.txt", valid)
				local runs = {}
				for index, name in { "missing", "incomplete", "complete" } do
					table.insert(runs, ("%s\tno\t600\t900\t%d\tworker\trunning\tcodex\n"):format(name, index + 10))
					fs.writeStringToFile(reports .. name .. ".last-message", "Final chat")
				end
				lane.put("runs.tsv", table.concat(runs))
				lane.clock.now = 1000
				lane.deps.secondary = CliHarnesses.codex({ models = MODELS })
				for _, action in { "tick", "status" } do
					local output = lane.show(action)
					expect(output):toContain(
						"missing\texited without a report\t"
							.. reports
							.. "missing.txt\tlast message: "
							.. reports
							.. "missing.last-message"
					)
					expect(output):toContain(
						"incomplete\texited with a report missing a summary block\t"
							.. reports
							.. "incomplete.txt\tlast message: "
							.. reports
							.. "incomplete.last-message"
					)
					expect(output):toContain("complete\treported\t" .. reports .. "complete.txt")
				end
				expect(fs.exists(reports .. "missing.txt")):toBe(false)
				expect(fs.readFileToString(reports .. "incomplete.txt")):toBe("Verdict: ready\n")
				expect(fs.readFileToString(reports .. "complete.txt")):toBe(valid)
				for _, name in { "missing", "incomplete", "complete" } do
					expect(fs.readFileToString(reports .. name .. ".last-message")):toBe("Final chat")
				end
			end
		)
		it("runs claude headless with the report on stdout under its own engine name", function()
			local harness = CliHarnesses.claude({ models = MODELS })
			expect(harness.engine):toBe("claude-cli")
			expect(harness.command):toBe("claude")
			expect(harness.reportOnStdout):toBe(true)
			expect(arguments(harness, "mid", "high")):toEqual({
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
		it("runs the Antigravity CLI with the brief as its print prompt under a chosen engine name", function()
			local harness = CliHarnesses.antigravity({ engine = "antigravity-claude", models = MODELS })
			expect(harness.engine):toBe("antigravity-claude")
			expect(harness.command):toBe("agy")
			expect(harness.reportOnStdout):toBe(true)
			expect(harness.promptFlag):toBe("--print")
			expect(arguments(harness, "deep")):toEqual({
				"--model",
				"deep",
				"--output-format",
				"text",
				"--dangerously-skip-permissions",
				"--add-dir",
				"/trees/a",
			})
			expect(arguments(harness, "deep", "high")[7]):toBe("high")
			expect(CliHarnesses.antigravity({ models = MODELS }).engine):toBe("antigravity-cli")
			local suffixed = CliHarnesses.antigravity({ effortInModel = true, models = MODELS })
			expect(arguments(suffixed, "deep", "low")):toEqual({
				"--model",
				"deep-low",
				"--output-format",
				"text",
				"--dangerously-skip-permissions",
				"--add-dir",
				"/trees/a",
			})
			expect(arguments(suffixed, "deep")[2]):toBe("deep-medium")
			expect(harness.exhaustedUntil("error: RESOURCE_EXHAUSTED for model\n", 1000)):toBe(4600)
			expect(harness.exhaustedUntil("error: unknown flag\n", 1000)):toBeNil()
		end)
		it("fits every built-in harness in one ordered secondaries list", function()
			local secondaries: { Queue.Harness } = {
				CliHarnesses.codex({ models = MODELS }),
				Antigravity.harness({ script = "/tools/antigravity-helper.luau" }),
				CliHarnesses.antigravity({ engine = "antigravity-claude", models = MODELS }),
				CliHarnesses.antigravity({ engine = "antigravity-gemini", models = MODELS }),
				CliHarnesses.claude({ models = MODELS }),
			}
			local engines: { string } = {}
			for _, harness in Queue.secondaries({ secondaries = secondaries }) do
				table.insert(engines, harness.engine)
			end
			expect(engines):toEqual({ "codex", "antigravity", "antigravity-claude", "antigravity-gemini", "claude-cli" })
			expect(secondaries[2].args("/trees/a", "/ops/a.txt", "pro", "high")[2]):toBe(
				"/tools/antigravity-helper.luau"
			)
		end)
		it("reads a usage limit as exhaustion and ignores ordinary failures", function()
			local harness = CliHarnesses.claude({ models = MODELS, retrySeconds = 120 })
			expect(harness.exhaustedUntil("Claude usage limit reached.\n", 1000)):toBe(1120)
			expect(harness.exhaustedUntil("error: unknown flag\n", 1000)):toBeNil()
		end)
	end)
end)
