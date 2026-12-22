--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local ReleaseOutcome = require("../../tools/lib/release-outcome")
local PublishSmoke = require("./publish-smoke")
local PublishTargets = require("./publish-targets")
local task = require("@std/task")

local STAGING: PublishTargets.Target =
	{ name = "staging", universeId = "10", placeId = "11", project = "default.project.json", output = "a.rbxl" }
local PRODUCTION: PublishTargets.Target =
	{ name = "production", universeId = "20", placeId = "21", project = "default.project.json", output = "b.rbxl" }

local function host(step: number, slowAfter: number?, timeoutSeconds: number?): PublishSmoke.Host
	local now = 100
	return {
		clock = function(): number
			now += step
			return now - step
		end,
		slowAfter = slowAfter,
		timeoutSeconds = timeoutSeconds,
	}
end

local function reading(ok: boolean, value: number?, detail: string?): PublishSmoke.Probe
	return function(): PublishSmoke.Reading
		return { ok = ok, value = value, detail = detail }
	end
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("post-publish smoke", function()
		it("classifies the probe's measurement and times the probe with the injected clock", function()
			local seen: { string } = {}
			local outcome = PublishSmoke.run(
				STAGING,
				"7",
				function(target: PublishTargets.Target, version: string): PublishSmoke.Reading
					table.insert(seen, target.placeId .. ":" .. version)
					return { ok = true, value = 12, detail = "spawned" }
				end,
				host(4, 30)
			)
			expect(seen):toEqual({ "11:7" })
			expect(outcome):toEqual({
				target = "staging",
				version = "7",
				release = "staging@7",
				result = "pass",
				value = 12,
				detail = "spawned",
				seconds = 4,
			})
			local slow = PublishSmoke.run(STAGING, "7", reading(true, 31), host(4, 30))
			expect(slow.result):toBe("slow")
			expect(slow.detail):toBe("publish_smoke_slow")
			expect(PublishSmoke.run(STAGING, "7", reading(true, 31), host(4)).result):toBe("pass")
			local elapsed = PublishSmoke.run(STAGING, "7", reading(true), host(40, 30))
			expect(elapsed.result):toBe("slow")
			expect(elapsed.value):toBe(40)
		end)

		it("refuses a probe that fails or throws and leaves an unusable reading unproven", function()
			local refused = PublishSmoke.run(STAGING, "7", reading(false, 3, "join rejected"), host(1, 30))
			expect(refused.result):toBe("refused")
			expect(refused.value):toBe(3)
			expect(refused.detail):toBe("join rejected")
			expect(PublishSmoke.run(STAGING, "7", reading(false), host(1)).detail):toBe("publish_smoke_refused")
			local thrown = PublishSmoke.run(STAGING, "7", function(): PublishSmoke.Reading
				error("socket closed", 0)
			end, host(2, 30))
			expect(thrown.result):toBe("refused")
			expect(thrown.detail):toBe("publish_smoke_probe_threw:socket closed")
			expect(thrown.seconds):toBe(2)
			local late = PublishSmoke.run(STAGING, "7", reading(true, 5), host(61, 30, 60))
			expect(late.result):toBe("unproven")
			expect(late.value):toBeNil()
			expect(late.detail):toBe("publish_smoke_timed_out:60s")
			expect(PublishSmoke.run(STAGING, "7", reading(true, 5), host(60, 30, 60)).result):toBe("pass")
			expect(PublishSmoke.run(STAGING, "7", reading(false), host(61, 30, 60)).result):toBe("refused")
			local invalid = PublishSmoke.run(STAGING, "7", reading(true, -1), host(1, 30))
			expect(invalid.result):toBe("unproven")
			expect(invalid.detail):toBe("publish_smoke_value_invalid")
			expect(PublishSmoke.run(STAGING, "7", reading(true, math.huge), host(1, 30)).result):toBe("unproven")
			expect(pcall(PublishSmoke.run, STAGING, "7 8", reading(true, 1), host(1))):toBe(false)
			expect(pcall(PublishSmoke.release, "stag@ing", "7")):toBe(false)
		end)

		it("leaves a stuck probe unproven when its limit passes and goes on to the next target", function()
			local limited = host(1, 30, 0.2)
			local outcomes = PublishSmoke.all(
				{ STAGING, PRODUCTION },
				{ staging = "7", production = "3" },
				function(target: PublishTargets.Target): PublishSmoke.Reading
					while target.name == "staging" do
						task.wait(0.05)
					end
					error("join rejected", 0)
				end,
				limited
			)
			expect(outcomes[1].result):toBe("unproven")
			expect(outcomes[1].detail):toBe("publish_smoke_timed_out:0.2s")
			expect(outcomes[2].result):toBe("refused")
			expect(outcomes[2].detail):toBe("publish_smoke_probe_threw:join rejected")
		end)

		it("probes each target at its own version", function()
			local outcomes = PublishSmoke.all(
				{ STAGING, PRODUCTION },
				{ staging = "7", production = "3" },
				function(target: PublishTargets.Target): PublishSmoke.Reading
					return { ok = target.name == "staging", value = 2 }
				end,
				host(1, 30)
			)
			expect(#outcomes):toBe(2)
			expect(outcomes[1].release):toBe("staging@7")
			expect(outcomes[1].result):toBe("pass")
			expect(outcomes[2].release):toBe("production@3")
			expect(outcomes[2].result):toBe("refused")
			expect(pcall(PublishSmoke.all, { STAGING, PRODUCTION }, { staging = "7" }, reading(true, 1), host(1))):toBe(
				false
			)
		end)

		it("records one release per target and version and reads each target's own history", function()
			local bytes: string? = nil
			bytes = ReleaseOutcome.record(bytes, PublishSmoke.release("staging", "7"), { result = "unproven" })
			bytes = PublishSmoke.record(bytes, PublishSmoke.run(STAGING, "7", reading(false), host(1, 30)))
			bytes = PublishSmoke.record(bytes, PublishSmoke.run(PRODUCTION, "3", reading(true, 31), host(1, 30)))
			expect(bytes):toBe("staging@7\trefused\t-\nproduction@3\tslow\t31\n")
			expect(ReleaseOutcome.refusal(bytes, 2, "New search")):toBeNil()
			expect(PublishSmoke.refusal(bytes, { "production" }, 2, "New search")):toBeNil()
			expect(PublishSmoke.refusal(bytes, { "production", "staging" }, 2, "New search")):toBe(
				"release_outcome_refused:staging@7"
			)
			expect(PublishSmoke.refusal(bytes, { "staging" }, 2, "Fix: join handshake")):toBeNil()
			expect(PublishSmoke.refusal(bytes, { "staging" }, nil, "New search")):toBeNil()
			bytes = PublishSmoke.record(bytes, PublishSmoke.run(STAGING, "8", reading(true, 4), host(1, 30)))
			expect(PublishSmoke.refusal(bytes, { "production", "staging" }, 2, "New search")):toBeNil()
			bytes = PublishSmoke.record(bytes, PublishSmoke.run(STAGING, "9", reading(true, 4), host(9, 30, 5)))
			bytes = PublishSmoke.record(bytes, PublishSmoke.run(STAGING, "10", reading(true, 4), host(9, 30, 5)))
			bytes = PublishSmoke.record(bytes, PublishSmoke.run(PRODUCTION, "4", reading(true, 4), host(1, 30)))
			expect(PublishSmoke.refusal(bytes, { "staging" }, 3, "New search")):toBeNil()
			expect(PublishSmoke.refusal(bytes, { "staging" }, 2, "New search")):toBe("release_outcome_unproven:2")
			expect(PublishSmoke.refusal(bytes, { "stag" }, 1, "New search")):toBeNil()
			expect(PublishSmoke.refusal(nil, { "staging" }, 1, "New search")):toBeNil()
		end)
	end)
end
