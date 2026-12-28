--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Brief = require("./lib/operator-brief")
local Checklist = require("./lib/checklist")

local RELEASE = string.rep("a", 40)
local NOW = 1767571200
local MOVES = { resume = "resume it", enter = "enter it", fix = "fix it" }

local function live(entry: Brief.Live): Brief.Release
	return { live = entry, limit = 20, moves = MOVES }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("operator summaries", function()
		it("prints routes in order and shares one model across efforts", function()
			local text = Brief.routing({
				{ engine = "first", models = { heavy = "large", medium = "middle", light = "small" } },
				{
					engine = "second",
					models = { heavy = "one", medium = "one", light = "one" },
					efforts = { heavy = "high", light = "low" },
				},
			})
			expect(text:match("light: (.+)$")):toBe(
				"first (large, middle, small); second (one, effort high/default/low)."
			)
			expect(Brief.routing({})):toBe("Routing: no helper is configured.")
		end)

		it("shows a live release, its entry result and a separate hold", function()
			local release =
				live({ release = RELEASE, subject = "New door", entry = { result = "pass", value = 8 }, ahead = 2 })
			expect(Brief.release(release)):toEqual({
				{ text = "aaaaaaaaa New door" },
				{ text = "entered in 8 s" },
				{ text = "2 commits on trunk since this release" },
			})
			expect(Brief.alert(release, NOW)):toBe(nil)
			release.held = { release = "v2", reason = "checks failed", cases = { "door", "stairs" } }
			local held = Brief.release(release)
			expect(held[4]):toEqual({
				text = "v2 is held: checks failed, 2 failing: door; stairs",
				move = "fix it",
				broken = true,
			})
		end)

		it("puts an unentered, slow or refused release first", function()
			local release = live({
				release = RELEASE,
				subject = "New door",
				publishedAt = NOW - 3720,
				entry = { result = "unproven" },
				ahead = 0,
			})
			expect(Brief.release(release)[2].move):toBe("enter it")
			expect(Brief.alert(release, NOW)):toBe(
				"RELEASE FIX FIRST | aaaaaaaaa live for 1h 2m | entry unproven | latest hold: none recorded"
			)
			assert(release.live).entry = { result = "slow", value = 31 }
			expect(Brief.release(release)[2].text):toBe("entering it took 31 s, over 20")
			expect(Brief.release({ moves = MOVES })):toEqual({ { text = "no published release identified" } })
		end)

		it("reads its own previous line to report checklist velocity", function()
			local before: Checklist.Tally = { rows = 4, counts = { pass = 1, fail = 2, other = 1 }, unscripted = 3 }
			local after: Checklist.Tally = { rows = 5, counts = { pass = 3, fail = 2 }, unscripted = 1 }
			expect(Brief.velocity("Velocity", before):match(" | (.+)$")):toBe("first check-in")
			local first = Brief.velocity("Velocity", before)
			local second = Brief.velocity("Velocity", after, first)
			expect(second:match("check%-in: (.+)$")):toBe(
				"pass +2, source-pass +0, partial +0, fail +0, unmeasured +0, other -1, without scenario -2"
			)
			expect(Brief.velocity("Velocity", after, second):find("+2", 1, true)):toBe(nil)
		end)

		it("makes a whole review due by age or once every assigned gap lands", function()
			local landed: { [string]: boolean } = { door = true }
			local cadence: Brief.Cadence = {
				name = "whole review",
				records = "Review completed 2026-01-03\n| 1 | `door` |\n| 2 | `stairs` |\nReview completed 2025-12-01\n| 1 | `old` |",
				completed = "Review completed",
				now = NOW,
				everyDays = 30,
				landed = function(lane)
					return landed[lane] == true
				end,
				move = "review everything",
			}
			expect(Brief.cadence(cadence)[1].text):toBe("whole review last completed 2026-01-03, 1 of 2 gaps open")
			landed.stairs = true
			expect(Brief.cadence(cadence)[1].text):toBe("whole review due: all 2 gaps from 2026-01-03 have landed")
			landed.stairs = nil
			cadence.everyDays = 1
			expect(Brief.cadence(cadence)[1].move):toBe("review everything")
			cadence.records = ""
			expect(Brief.cadence(cadence)[1].text):toBe("whole review due: no completed run is recorded")
		end)

		it("adds urgent lines above the composed next move", function()
			local brief = Brief.compose({}, "pick the next item", 3)
			expect(Brief.prepend(brief, {})):toBe(brief)
			expect(Brief.prepend(brief, { "read report" }):match("^(.-)\nBroken")):toBe(
				"Next\n  read report\n  pick the next item"
			)
		end)
	end)
end
