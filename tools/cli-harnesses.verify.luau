--!strict
local fs = require("@std/fs")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Antigravity = require("./lib/antigravity-harness")
local CliHarnesses = require("./lib/cli-harnesses")
local Queue = require("./lib/lane-operations")

local MODELS = { heavy = "deep", medium = "mid", light = "quick" }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("cli harnesses", function()
		test.it("runs codex in the lane's worktree and writes the last message beside the report", function()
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
				"/ops/reports/a.last-message",
				"-",
			})
			test.expect(harness.args("/trees/a", "/ops/reports/a.txt", "deep", "high")[5]):toBe("-c")
			test.expect(harness.args("/trees/a", "/ops/reports/a.txt", "deep", "high")[6])
				:toBe("model_reasoning_effort=high")
		end)

		test.it("identifies missing and incomplete Codex reports at exit while preserving the evidence", function()
			Temporary.run(Temporary.root(), "codex-reports", function(repo)
				local root = repo .. "/ops"
				local reports = root .. "/reports/"
				local trees = repo .. "/trees"
				fs.createDirectory(reports, { makeParents = true })
				local valid =
					"Verdict: ready\nCommits: none\nChecks: none\nFrames: none\nUnproven: none\nNext: review\n"
				fs.writeStringToFile(reports .. "incomplete.txt", "Verdict: ready\n")
				fs.writeStringToFile(reports .. "complete.txt", valid)
				local runs = {}
				for index, name in { "missing", "incomplete", "complete" } do
					table.insert(runs, ("%s\tno\t600\t900\t%d\tworker\trunning\tcodex\n"):format(name, index + 10))
					fs.writeStringToFile(reports .. name .. ".last-message", "Final chat")
				end
				fs.writeStringToFile(root .. "/runs.tsv", table.concat(runs))
				local printed: { string } = {}
				local deps: Queue.Deps = {
					primary = { engine = "native", models = MODELS, native = true },
					secondary = CliHarnesses.codex({ models = MODELS }),
					now = function()
						return 1000
					end,
					identity = function()
						return nil
					end,
					helpers = function()
						return {}
					end,
					hygiene = function() end,
					executable = function()
						return nil
					end,
					land = function()
						error("unexpected landing")
					end,
					run = function()
						error("unexpected command")
					end,
					print = function(line)
						table.insert(printed, line)
					end,
				}
				local policy: Queue.Policy = {
					stateDir = "ops",
					resource = "editor",
					slots = function()
						return 1
					end,
					caps = { minimum = 60, maximum = 3600 },
					main = "trunk",
					branchPrefix = "work/",
				}
				for _, action in { "tick", "status" } do
					table.clear(printed)
					Queue.run(policy, action, repo, trees, deps)
					local output = table.concat(printed, "\n")
					test.expect(output):toContain(
						"missing\texited without a report\t"
							.. reports
							.. "missing.txt\tlast message: "
							.. reports
							.. "missing.last-message"
					)
					test.expect(output):toContain(
						"incomplete\texited with a report missing a summary block\t"
							.. reports
							.. "incomplete.txt\tlast message: "
							.. reports
							.. "incomplete.last-message"
					)
					test.expect(output):toContain("complete\treported\t" .. reports .. "complete.txt")
				end
				test.expect(fs.exists(reports .. "missing.txt")):toBe(false)
				test.expect(fs.readFileToString(reports .. "incomplete.txt")):toBe("Verdict: ready\n")
				test.expect(fs.readFileToString(reports .. "complete.txt")):toBe(valid)
				for _, name in { "missing", "incomplete", "complete" } do
					test.expect(fs.readFileToString(reports .. name .. ".last-message")):toBe("Final chat")
				end
				return true
			end)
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

		test.it("runs the Antigravity CLI with the brief as its print prompt under a chosen engine name", function()
			local harness = CliHarnesses.antigravity({ engine = "antigravity-claude", models = MODELS })
			test.expect(harness.engine):toBe("antigravity-claude")
			test.expect(harness.command):toBe("agy")
			test.expect(harness.reportOnStdout):toBe(true)
			test.expect(harness.promptFlag):toBe("--print")
			test.expect(harness.args("/trees/a", "/ops/reports/a.txt", "deep", nil)):toEqual({
				"--model",
				"deep",
				"--output-format",
				"text",
				"--dangerously-skip-permissions",
				"--add-dir",
				"/trees/a",
			})
			test.expect(harness.args("/trees/a", "/ops/reports/a.txt", "deep", "high")[7]):toBe("high")
			test.expect(CliHarnesses.antigravity({ models = MODELS }).engine):toBe("antigravity-cli")
			local suffixed = CliHarnesses.antigravity({ effortInModel = true, models = MODELS })
			test.expect(suffixed.args("/trees/a", "/ops/reports/a.txt", "deep", "low")):toEqual({
				"--model",
				"deep-low",
				"--output-format",
				"text",
				"--dangerously-skip-permissions",
				"--add-dir",
				"/trees/a",
			})
			test.expect(suffixed.args("/trees/a", "/ops/reports/a.txt", "deep", nil)[2]):toBe("deep-medium")
			test.expect(harness.exhaustedUntil("error: RESOURCE_EXHAUSTED for model\n", 1000)):toBe(4600)
			test.expect(harness.exhaustedUntil("error: unknown flag\n", 1000)):toBeNil()
		end)

		test.it("fits every built-in harness in one ordered secondaries list", function()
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
			test.expect(engines)
				:toEqual({ "codex", "antigravity", "antigravity-claude", "antigravity-gemini", "claude-cli" })
			test.expect(secondaries[2].args("/trees/a", "/ops/a.txt", "pro", "high")[2])
				:toBe("/tools/antigravity-helper.luau")
		end)

		test.it("reads a usage limit as exhaustion and ignores ordinary failures", function()
			local harness = CliHarnesses.claude({ models = MODELS, retrySeconds = 120 })
			test.expect(harness.exhaustedUntil("Claude usage limit reached.\n", 1000)):toBe(1120)
			test.expect(harness.exhaustedUntil("error: unknown flag\n", 1000)):toBeNil()
		end)
	end)
end
