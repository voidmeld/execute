--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local PublishTargets = require("./publish-targets")

local function row(name: string, universeId: string, placeId: string, output: string?): PublishTargets.Row
	return { name = name, universeId = universeId, placeId = placeId, project = "default.project.json", output = output }
end

local function matrix(): { PublishTargets.Target }
	return assert(PublishTargets.matrix({ row("staging", "10", "11"), row("production", "20", "21", "out/live.rbxl") }))
end

local function refusal(rows: { PublishTargets.Row }): string?
	local targets, problem = PublishTargets.matrix(rows)
	assert(targets == nil, "expected the matrix to be refused")
	return problem
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("publish targets", function()
		it("keeps declared order and derives a missing output from the target name", function()
			local targets = matrix()
			expect(#targets):toBe(2)
			expect(targets[1]):toEqual({
				name = "staging",
				universeId = "10",
				placeId = "11",
				project = "default.project.json",
				output = "build/staging.rbxl",
			})
			expect(targets[2].output):toBe("out/live.rbxl")
			expect(PublishTargets.buildCommand(targets[2])):toEqual({
				"rojo",
				"build",
				"default.project.json",
				"--output",
				"out/live.rbxl",
			})
		end)

		it("refuses a matrix that cannot name one build and one place per target", function()
			expect(refusal({})):toBe("publish_targets_empty")
			expect(refusal({ row("staging", "10", "11"), row("bad name", "20", "21") })):toBe(
				"publish_target_name_invalid:2"
			)
			expect(refusal({ row("", "10", "11") })):toBe("publish_target_name_invalid:1")
			expect(refusal({ row("staging", "10", "11"), row("staging", "20", "21") })):toBe(
				"publish_target_name_duplicate:staging"
			)
			expect(refusal({ row("staging", "ten", "11") })):toBe("publish_target_universe_invalid:staging")
			expect(refusal({ row("staging", "10", "011") })):toBe("publish_target_place_invalid:staging")
			expect(refusal({ row("staging", "10", "11"), row("production", "10", "11") })):toBe(
				"publish_target_place_duplicate:production"
			)
			expect(refusal({ { name = "staging", universeId = "10", placeId = "11", project = "" } })):toBe(
				"publish_target_project_missing:staging"
			)
			expect(refusal({ row("staging", "10", "11", "") })):toBe("publish_target_output_missing:staging")
			expect(refusal({ { name = "staging", universeId = "10", placeId = "11", project = "--watch" } })):toBe(
				"publish_target_project_invalid:staging"
			)
			expect(refusal({ row("staging", "10", "11", "-o") })):toBe("publish_target_output_invalid:staging")
			expect(refusal({ row("staging", "10", "11"), row("production", "20", "21", "build/staging.rbxl") })):toBe(
				"publish_target_output_duplicate:production"
			)
			expect(PublishTargets.matrix({ row("staging", "10", "11"), row("production", "10", "12") })):toBeTruthy()
		end)

		it("selects named targets in matrix order and refuses an unknown or empty selection", function()
			local targets = matrix()
			local selected = assert(PublishTargets.select(targets, { "production", "staging", "production" }))
			expect(#selected):toBe(2)
			expect(selected[1].name):toBe("staging")
			expect(selected[2].name):toBe("production")
			expect(#assert(PublishTargets.select(targets, { "production" }))):toBe(1)
			local none, problem = PublishTargets.select(targets, { "staging", "canary" })
			expect(none):toBeNil()
			expect(problem):toBe("publish_target_unknown:canary")
			local empty, emptyProblem = PublishTargets.select(targets, {})
			expect(empty):toBeNil()
			expect(emptyProblem):toBe("publish_targets_empty")
		end)

		it("builds every target and reports each failure without stopping", function()
			local commands: { string } = {}
			local builds = PublishTargets.build(matrix(), function(command: { string }): PublishTargets.CommandResult
				table.insert(commands, table.concat(command, " "))
				if #commands == 1 then
					return { exitcode = 2, stdout = "reading project\n", stderr = "missing file\n\n" }
				end
				return { exitcode = 0, stdout = "", stderr = "" }
			end)
			expect(commands):toEqual({
				"rojo build default.project.json --output build/staging.rbxl",
				"rojo build default.project.json --output out/live.rbxl",
			})
			expect(builds[1].ok):toBe(false)
			expect(builds[1].detail):toBe("build_exit_2:missing file")
			expect(builds[2].ok):toBe(true)
			expect(builds[2].detail):toBe("built out/live.rbxl")
			local thrown = PublishTargets.build(matrix(), function(command: { string }): PublishTargets.CommandResult
				if command[5] == "build/staging.rbxl" then
					error("rojo not found", 0)
				end
				return { exitcode = 1, stdout = "", stderr = "" }
			end)
			expect(thrown[1].detail):toBe("build_threw:rojo not found")
			expect(thrown[2].detail):toBe("build_exit_1:no output")
			expect(thrown[2].target.name):toBe("production")
		end)

		it("publishes in order and attempts nothing after the first unsettled target", function()
			local attempted: { string } = {}
			local rows = PublishTargets.each(
				matrix(),
				function(target: PublishTargets.Target): (string, string, string?)
					table.insert(attempted, target.name)
					return "PUBLISHED", "published", "7"
				end
			)
			expect(attempted):toEqual({ "staging", "production" })
			expect(rows[2].version):toBe("7")
			expect(PublishTargets.settled(rows)):toBeNil()

			attempted = {}
			rows = PublishTargets.each(matrix(), function(target: PublishTargets.Target): (string, string, string?)
				table.insert(attempted, target.name)
				return "HOLD", "readback_unavailable", "8"
			end)
			expect(attempted):toEqual({ "staging" })
			expect(rows[1].status):toBe("HOLD")
			expect(rows[1].version):toBe("8")
			expect(rows[2].status):toBe("SKIPPED")
			expect(rows[2].reason):toBe("publish_target_not_attempted")
			local unsettled = assert(PublishTargets.settled(rows))
			expect(unsettled.target.name):toBe("staging")
			expect(unsettled.reason):toBe("readback_unavailable")

			rows = PublishTargets.each(matrix(), function(target: PublishTargets.Target): (string, string, string?)
				if target.name == "production" then
					error("journal closed", 0)
				end
				return "PUBLISHED", "published", "9"
			end)
			expect(rows[1].status):toBe("PUBLISHED")
			expect(rows[2].status):toBe("AMBIGUOUS")
			expect(rows[2].reason):toBe("publish_target_threw:journal closed")
			expect(assert(PublishTargets.settled(rows)).target.name):toBe("production")
			expect(PublishTargets.settled({})):toBe(nil)
		end)
	end)
end
