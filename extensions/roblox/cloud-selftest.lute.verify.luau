--!strict
local json = require("@std/json")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local SelfTest = require("./cloud-selftest")

local COMMIT = string.rep("a", 40)
local TARGET: SelfTest.Target = { name = "live", universeId = "10", placeId = "20", version = "7", commit = COMMIT }

local function result(changes: { [string]: json.Value }): { unknown }
	local lines: json.Array = { "SELF|start", "SELF|ok=true|12 checks" }
	local row: { [string]: json.Value } = {
		booted = true,
		placeVersion = 7,
		commit = COMMIT,
		lines = lines,
	}
	for key, value in changes do
		row[key] = value
	end
	return { json.serialize(row) }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("cloud self-test", function()
		it("fills a task template with literals and refuses missing or unused values", function()
			local code = SelfTest.code("local wait, mark = {{SECONDS}}, {{MARK}}", { SECONDS = 270, MARK = 'a"b' })
			expect(code):toBe('local wait, mark = 270, "a\\"b"')
			expect((pcall(SelfTest.code, "{{MARK}}", {}))):toBe(false)
			expect((pcall(SelfTest.code, "", { MARK = "x" }))):toBe(false)
		end)

		it("passes only a booted place of the expected version and commit", function()
			expect(SelfTest.decode(TARGET, "SELF|", result({})).passed):toBe(true)
			local cases: { [string]: { unknown } } = {
				self_test_result_missing = { 5 },
				["self_test_boot_failed:no store"] = result({ booted = false, refusal = "no store" }),
				["self_test_version_mismatch:8"] = result({ placeVersion = 8 }),
				["self_test_commit_mismatch:other"] = result({ commit = "other" }),
				self_test_silent = result({ lines = { "note SELF|ok=true|", "SELF|start" } }),
				["SELF|ok=false|2 failed"] = result({ lines = { "SELF|ok=true|", "SELF|ok=false|2 failed" } }),
			}
			for detail, results in cases do
				local verdict = SelfTest.decode(TARGET, "SELF|", results)
				expect(verdict.detail):toBe(detail)
				expect(verdict.passed):toBe(false)
			end
			expect(SelfTest.decode(TARGET, "SELF|", {}).detail):toBe("self_test_result_missing")
		end)

		it("reuses a stored pass and boots again after a stored failure", function()
			local boots = 0
			local function fresh(): SelfTest.Verdict
				boots += 1
				return SelfTest.decode(TARGET, "SELF|", result({}))
			end
			local stored = SelfTest.decode(TARGET, "SELF|", result({}))
			expect(SelfTest.resolve(stored, fresh).source):toBe("stored")
			expect(boots):toBe(0)
			stored.passed = false
			expect(SelfTest.resolve(stored, fresh).source):toBe("fresh")
			expect(boots):toBe(1)
		end)

		it("keeps target order, turns a thrown boot into a failure and names the first gap", function()
			local other = table.clone(TARGET)
			other.name = "lobby"
			local verdicts = SelfTest.all({ TARGET, other }, 2, function(target)
				assert(target.name == "live", "no server")
				return SelfTest.decode(target, "SELF|", result({}))
			end)
			expect(SelfTest.line(verdicts[1])):toBe("live pass version=7 source=fresh SELF|ok=true|12 checks")
			expect(verdicts[2].detail:find("self_test_threw:", 1, true)):toBe(1)
			expect(assert(SelfTest.unproven(verdicts)):find("self_test_unproven:lobby:", 1, true)):toBe(1)
			expect(SelfTest.unproven({ verdicts[1] })):toBe(nil)
			expect(SelfTest.unproven({})):toBe("self_test_targets_missing")
		end)

		it("waits for submission quota within one deadline", function()
			local now = 0
			local clock: SelfTest.Clock = {
				now = function()
					return now
				end,
				sleep = function(seconds)
					now += seconds
				end,
			}
			local quota: SelfTest.Quota = { seconds = 20, delay = 1, maxDelay = 4 }
			local answers = { 429, 503, 200 }
			local calls = 0
			local function send(): number
				calls += 1
				return answers[calls] or 429
			end
			local function busy(status: number): boolean
				return status ~= 200
			end
			expect(SelfTest.submit(send, busy, quota, clock)):toBe(200)
			expect(now):toBe(3)
			now = 0
			expect(SelfTest.submit(send, busy, quota, clock)):toBe(429)
			expect(now < 20):toBe(true)
		end)

		it("repeats only unavailable groups and never counts an empty report as a pass", function()
			local groups: { SelfTest.Group } = {
				{ id = "a", paths = { "a1", "a2" } },
				{ id = "b", paths = { "b1" } },
				{ id = "c", paths = { "c1" } },
				{ id = "d", paths = { "d1" } },
				{ id = "e", paths = { "e1" } },
			}
			local repeated: { string } = {}
			local outcome = SelfTest.groups(groups, 2, function(group): SelfTest.Report?
				assert(group.id ~= "c", "task lost")
				if group.id == "d" then
					return nil
				elseif group.id == "e" then
					return { passed = 0, total = 0 }
				end
				return { passed = 1, total = if group.id == "a" then 1 else 2 }
			end, function(group): SelfTest.Report?
				table.insert(repeated, group.id)
				return if group.id == "c" then { passed = 1, total = 1 } else nil
			end)
			expect(outcome):toEqual({
				passed = { "a1", "a2", "c1" },
				failed = { "b1", "e1" },
				unavailable = { "d1" },
			})
			expect(repeated):toEqual({ "c", "d" })
		end)
	end)
end
