--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local ReleaseJournal = require("./lib/release-journal")
local ReleasePlan = require("./lib/release-plan")

local COMMIT = string.rep("a", 40)

local function draft(): ReleasePlan.Plan
	return {
		commit = COMMIT,
		summary = 'Faster "first join"',
		ships = { "join handshake", "lobby lighting" },
		gates = {
			{ name = "build", required = true },
			{ name = "checks", required = true },
			{ name = "lint", required = false },
		},
		destinations = {
			{ name = "staging", universeId = "10", placeId = "11", channel = "staging" },
			{ name = "notes" },
		},
		createdAt = 1700000000,
	}
end

local function refusal(change: (ReleasePlan.Plan) -> ()): string?
	local plan = draft()
	change(plan)
	local created, problem = ReleasePlan.create(plan)
	assert(created == nil, "expected the plan to be refused")
	return problem
end

local function store(files: { [string]: string }, failing: string?): ReleaseJournal.Store
	return {
		read = function(path: string): string?
			return files[path]
		end,
		write = function(path: string, bytes: string)
			assert(path ~= failing, "disk full")
			files[path] = bytes
		end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("release plan", function()
		it("creates a copy of a complete plan and refuses an incomplete one", function()
			local source = draft()
			local plan = assert(ReleasePlan.create(source))
			expect(plan):toEqual(draft())
			table.insert(source.ships, "late addition")
			source.gates[1].required = false
			expect(#plan.ships):toBe(2)
			expect(plan.gates[1].required):toBe(true)
			expect(refusal(function(plan)
				plan.commit = "abc123"
			end)):toBe("release_plan_commit_invalid")
			expect(refusal(function(plan)
				plan.commit = string.rep("A", 40)
			end)):toBe("release_plan_commit_invalid")
			expect(refusal(function(plan)
				plan.summary = "  "
			end)):toBe("release_plan_summary_missing")
			expect(refusal(function(plan)
				plan.ships = {}
			end)):toBe("release_plan_ships_missing")
			expect(refusal(function(plan)
				plan.ships = { "join handshake", "" }
			end)):toBe("release_plan_ships_missing")
			expect(refusal(function(plan)
				plan.createdAt = 12.5
			end)):toBe("release_plan_created_invalid")
			expect(refusal(function(plan)
				plan.gates[2].name = ""
			end)):toBe("release_plan_gate_invalid:2")
			expect(refusal(function(plan)
				plan.gates[3].name = "build"
			end)):toBe("release_plan_gate_duplicate:build")
			expect(refusal(function(plan)
				plan.destinations = {}
			end)):toBe("release_plan_destinations_missing")
			expect(refusal(function(plan)
				plan.destinations[2].name = ""
			end)):toBe("release_plan_destination_invalid:2")
			expect(refusal(function(plan)
				plan.destinations[1].channel = ""
			end)):toBe("release_plan_destination_invalid:1")
			expect(refusal(function(plan)
				plan.destinations[2].name = "staging"
			end)):toBe("release_plan_destination_duplicate:staging")
			expect(refusal(function(plan)
				plan.destinations[1].placeId = "eleven"
			end)):toBe("release_plan_destination_id_invalid:staging")
			expect(refusal(function(plan)
				plan.destinations[1].universeId = "0"
			end)):toBe("release_plan_destination_id_invalid:staging")
			local gateless = draft()
			gateless.gates = {}
			expect(ReleasePlan.create(gateless)):toBeTruthy()
		end)

		it("encodes the same text for the same plan and decodes it back", function()
			local plan = assert(ReleasePlan.create(draft()))
			local bytes = ReleasePlan.encode(plan)
			expect(bytes):toBe(table.concat({
				"{",
				'  "commit":"' .. COMMIT .. '",',
				'  "createdAt":1700000000,',
				'  "summary":"Faster \\"first join\\"",',
				'  "ships":[',
				'    "join handshake",',
				'    "lobby lighting"',
				"  ],",
				'  "gates":[',
				'    {"name":"build","required":true},',
				'    {"name":"checks","required":true},',
				'    {"name":"lint","required":false}',
				"  ],",
				'  "destinations":[',
				'    {"name":"staging","universeId":"10","placeId":"11","channel":"staging"},',
				'    {"name":"notes"}',
				"  ]",
				"}",
				"",
			}, "\n"))
			expect(ReleasePlan.decode(bytes)):toEqual(plan)
			local gateless = draft()
			gateless.gates = {}
			local plain = assert(ReleasePlan.create(gateless))
			expect(ReleasePlan.decode(ReleasePlan.encode(plain))):toEqual(plain)
		end)

		it("refuses bytes that are not a plan or that hold an invalid plan", function()
			local bytes = ReleasePlan.encode(assert(ReleasePlan.create(draft())))
			local function problem(damaged: string): string?
				local plan, reason = ReleasePlan.decode(damaged)
				assert(plan == nil, "expected the bytes to be refused")
				return reason
			end
			expect(problem("not json")):toBe("release_plan_invalid")
			expect(problem("[]")):toBe("release_plan_invalid")
			expect(problem((bytes:gsub('"summary":"[^\n]+', '"summary":7,')))):toBe("release_plan_invalid")
			expect(problem((bytes:gsub('  "ships"', '  "operator":"someone",\n  "ships"')))):toBe(
				"release_plan_invalid"
			)
			expect(problem((bytes:gsub('"lobby lighting"', "3")))):toBe("release_plan_invalid")
			expect(problem((bytes:gsub('"required":false', '"required":"no"')))):toBe("release_plan_invalid")
			expect(problem((bytes:gsub('"required":false', '"required":false,"owner":"x"')))):toBe(
				"release_plan_invalid"
			)
			expect(problem((bytes:gsub('"placeId":"11"', '"placeId":11')))):toBe("release_plan_invalid")
			expect(problem((bytes:gsub('{"name":"notes"}', '{"name":"notes","key":"x"}')))):toBe("release_plan_invalid")
			expect(problem((bytes:gsub(COMMIT, "abc")))):toBe("release_plan_commit_invalid")
			expect(problem((bytes:gsub('"name":"notes"', '"name":"staging"')))):toBe(
				"release_plan_destination_duplicate:staging"
			)
		end)

		it("writes a plan once and refuses a different plan at the same path", function()
			local files: { [string]: string } = {}
			local plan = assert(ReleasePlan.create(draft()))
			expect(ReleasePlan.write(store(files), "journal/plan.json", plan)):toBeNil()
			expect(files["journal/plan.json"]):toBe(ReleasePlan.encode(plan))
			expect(ReleasePlan.write(store(files), "journal/plan.json", plan)):toBeNil()
			local changed = draft()
			changed.ships = { "join handshake" }
			expect(ReleasePlan.write(store(files), "journal/plan.json", assert(ReleasePlan.create(changed)))):toBe(
				"immutable_receipt_exists"
			)
			expect(files["journal/plan.json"]):toBe(ReleasePlan.encode(plan))
			expect(ReleasePlan.write(store({}, "journal/plan.json"), "journal/plan.json", plan)):toBe(
				"receipt_write_failed"
			)
			local lossy = store({})
			lossy.read = function(): string?
				return nil
			end
			expect(ReleasePlan.write(lossy, "journal/plan.json", plan)):toBe("receipt_readback_failed")
		end)

		it("admits a destination only when it is planned and every required gate passed", function()
			local plan = assert(ReleasePlan.create(draft()))
			expect(ReleasePlan.problem(plan, nil, "staging")):toBe("release_plan_gate_unproven:build")
			local results = ReleasePlan.gate(plan, nil, "build", true, "2 targets")
			expect(ReleasePlan.problem(plan, results, "staging")):toBe("release_plan_gate_unproven:checks")
			local failed = ReleasePlan.gate(plan, results, "checks", false, "3 failed")
			expect(ReleasePlan.problem(plan, failed, "staging")):toBe("release_plan_gate_failed:checks")
			expect(ReleasePlan.problem(plan, results, "staging")):toBe("release_plan_gate_unproven:checks")
			local passed = ReleasePlan.gate(plan, failed, "checks", true, "")
			expect(ReleasePlan.problem(plan, passed, "staging")):toBeNil()
			expect(ReleasePlan.problem(plan, passed)):toBeNil()
			expect(ReleasePlan.problem(plan, passed, "production")):toBe(
				"release_plan_destination_unplanned:production"
			)
			local linted = ReleasePlan.gate(plan, passed, "lint", false, "2 warnings")
			expect(ReleasePlan.problem(plan, linted, "notes")):toBeNil()
			local unplanned, problem = ReleasePlan.gate(plan, passed, "review", true, "")
			expect(problem):toBe("release_plan_gate_unplanned:review")
			expect(unplanned):toEqual(passed)
			expect(ReleasePlan.lines(plan, linted)):toEqual({
				"release plan aaaaaaaaaaaa created 1700000000",
				'summary: Faster "first join"',
				"ships: join handshake",
				"ships: lobby lighting",
				"gate build required: passed (2 targets)",
				"gate checks required: passed",
				"gate lint optional: failed (2 warnings)",
				"destination staging channel=staging universe=10 place=11",
				"destination notes",
			})
			expect(ReleasePlan.lines(plan)[5]):toBe("gate build required: unproven")
		end)
	end)
end
