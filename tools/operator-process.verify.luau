--!strict
local Bdd = require("@verify/src/bdd")
local Brief = require("./lib/operator-brief")
local Process = require("./lib/operator-process")
local Verify = require("@verify/src/core")

local SEAT: Process.Seat = { as = "an established user on a phone", move = "use it and record a clip" }
local GATE: Process.Gate = { name = "fixture gate", pattern = "fixture%-gate%.luau$", move = "write the gate" }

local function budget(): Process.Budget
	return {
		used = "used (%d+)%%",
		left = { "(%d+%.?%d*) h to reset", "(%d+%.?%d*) h left" },
		staleAfter = 3 * 3600,
		window = 86400,
		time = function(stamp)
			return ((stamp.day * 24 + stamp.hour) * 60 + stamp.min) * 60
		end,
		read = "read the usage",
		over = "start no helper",
	}
end

local function line(day: number, hour: number, used: number, left: number, unit: string?): string
	return ("- 2026-01-%02d %02d:00 used %d%%, other 9%%, %d %s"):format(day, hour, used, left, unit or "h to reset")
end

local function judge(releases: { string }, quiet: { [string]: boolean }?): Brief.Item
	return Process.judge({
		label = "2026-01-01 run 3 at b0",
		build = "b0",
		releases = releases,
		every = 3,
		counted = "visible releases",
		move = "brief the judge",
		after = function(build, release)
			return release > build
		end,
		visible = function(previous, release)
			return previous < release and not (quiet and quiet[release])
		end,
	})[1]
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("operator process", function()
		test.it("refuses dispatch until reports are read and overdue finished work is resolved", function()
			local function action(lane: string): string
				return "resolve " .. lane
			end
			local finished = { { lane = "a", finishedAt = 10 } }
			local blockers = Process.finishFirst({ "b" }, finished, 21, 10, action, action)
			expect(#blockers):toBe(2)
			expect(pcall(Process.requireFinished, blockers)):toBe(false)
			expect(pcall(Process.requireFinished, {})):toBe(true)
			expect(blockers[1].broken):toBe(true)
			expect(blockers[1].move):toBe("resolve b")
			expect(blockers[2].broken):toBe(true)
			expect(blockers[2].move):toBe("resolve a")
			expect(#Process.finishFirst({}, finished, 20, 10, action, action)):toBe(0)
		end)

		test.it("uses the first weakest layer of the latest row and counts every running lane", function()
			local rows = {
				{ { name = "Import", rank = 0, finding = "old" } },
				{
					{ name = "Search", rank = 3, finding = "works" },
					{ name = "Export", rank = 1, finding = "drops labels" },
					{ name = "Print", rank = 1, finding = "slow" },
				},
			}
			local items = Process.mission(rows, { "Export", "" }, 0.6, "review allocation")
			expect(items[1].text):toBe("Export: drops labels")
			expect(items[2].text):toBe("1 of 2 running lanes name Export (target 60%)")
			expect(items[2].broken):toBe(true)
			expect(Process.mission(rows, { "Export", "" }, 0.5, "review")[2].move):toBeNil()
			expect(Process.mission(rows, {}, 1, "review")[2].broken):toBeNil()
			expect(Process.mission({}, {}, 1, "grade")[1].broken):toBe(true)
		end)

		test.it("counts releases on the requested day by their retained enqueue reason", function()
			local releases: { Process.Release } = {
				{ day = "today", reason = "visible" },
				{ day = "today" },
				{ day = "yesterday", reason = "internal" },
			}
			local function visible(reason: string): boolean
				return reason == "visible"
			end
			local item = Process.releaseShare(releases, "today", visible, 0.5, "review")[1]
			expect(item.text):toBe("1 of 2 releases were user-visible on today (target 50%)")
			expect(item.broken):toBeNil()
			expect(Process.releaseShare(releases, "today", visible, 1, "review")[1].move):toBe("review")
			expect(Process.releaseShare(releases, "tomorrow", visible, 1, "review")[1].broken):toBeNil()
		end)

		test.it("lists only outstanding owner actions as information", function()
			local items = Process.ownerWaits("- [ ] Choose scope\r\n- [x] Pick name\n- [ ] Grant access")
			expect(#items):toBe(2)
			expect(items[1].text):toBe("Choose scope")
			expect(items[2].text):toBe("Grant access")
			expect(items[2].move):toBeNil()
			expect(Process.ownerWaits("- [x] Done")[1].text):toBe("nothing waits on the owner")
		end)
		test.it("asks for an entry as an established user until the live release has one with evidence", function()
			local missing = Process.entered(Process.entry(nil, "r2"), "r2", SEAT)[1]
			expect(missing.text):toBe("nobody has entered r2 as an established user on a phone")
			expect(missing.move):toBe(SEAT.move)
			expect(missing.broken):toBe(true)
			local bytes = Process.recordEntry(nil, "r1", { who = "Old Account", evidence = "clips/r1.mp4" }, 9)
			expect(Process.entered(Process.entry(bytes, "r2"), "r2", SEAT)[1].broken):toBe(true)
			bytes = Process.recordEntry(bytes, "r2", { who = "First", evidence = "a.mp4" }, 1)
			bytes = Process.recordEntry(bytes, "r2", { who = "Second", evidence = "b.mp4" }, 1)
			local found = Process.entered(Process.entry(bytes, "r2"), "r2", SEAT)[1]
			expect(found.text):toBe("entered as an established user on a phone: Second, b.mp4")
			expect(found.broken):toBeNil()
			expect(found.move):toBeNil()
		end)

		test.it("refuses an entry without evidence and a damaged ledger", function()
			local entry: Process.Entry = { who = "Old Account", evidence = "clip.mp4" }
			expect(pcall(Process.recordEntry, nil, "r1", entry, nil)):toBe(false)
			expect(pcall(Process.recordEntry, nil, "r1", entry, 0)):toBe(false)
			expect(pcall(Process.recordEntry, nil, "r 1", entry, 9)):toBe(false)
			expect(pcall(Process.recordEntry, nil, "r1", { who = "a\tb", evidence = "clip.mp4" }, 9)):toBe(false)
			expect(pcall(Process.recordEntry, nil, "r1", { who = "a", evidence = "my clip.mp4" }, 9)):toBe(false)
			expect(pcall(Process.entry, "r1 a clip.mp4\n", "r1")):toBe(false)
		end)

		test.it("lists a missing gate as broken and names the one that exists", function()
			local missing = Process.gate("checks/01-first.luau\nchecks/02-second.luau", GATE)[1]
			expect(missing.text):toBe("no fixture gate runs before a release")
			expect(missing.broken):toBe(true)
			expect(missing.move):toBe(GATE.move)
			local found = Process.gate("checks/01-first.luau\nchecks/09-fixture-gate.luau", GATE)[1]
			expect(found.text):toBe("fixture gate: checks/09-fixture-gate.luau")
			expect(found.broken):toBeNil()
		end)

		test.it("reads the last judge run and the build it judged from a scoreboard", function()
			local board =
				"| Run | Search |\n| --- | --- |\n| 2026-01-01 run 1 at a1 | weak |\n| 2026-01-09 run 2 at b0 | fair |"
			local label, build = Process.lastRun(board)
			expect(label):toBe("2026-01-09 run 2 at b0")
			expect(build):toBe("b0")
			label, build = Process.lastRun("| 2026-01-09 run 2 | fair |")
			expect(label):toBe("2026-01-09 run 2")
			expect(build):toBeNil()
			expect((Process.lastRun("| Run | Search |"))):toBeNil()
		end)

		test.it("asks for the judge after the configured number of visible releases since its last run", function()
			local waiting = judge({ "a9", "b1", "b1", "b2" })
			expect(waiting.text):toBe("2 visible releases since 2026-01-01 run 3 at b0")
			expect(waiting.move):toBeNil()
			local due = judge({ "b1", "b2", "b3" })
			expect(due.text):toBe("judge due: 3 visible releases since 2026-01-01 run 3 at b0")
			expect(due.move):toBe("brief the judge")
			expect(due.broken):toBeNil()
			expect(judge({ "b1", "b2", "b3" }, { b2 = true }).move):toBeNil()
			expect(judge({ "b1", "b2", "b3", "b4" }, { b2 = true }).move):toBe("brief the judge")
		end)

		test.it("lists an idle simplification lane as broken only while the size is over its target", function()
			local size: Process.Size =
				{ what = "tools", lines = 420, target = 190, running = false, move = "brief one" }
			local idle = Process.simplify(size)
			expect(idle[1].text):toBe("tools: 420 lines, target 190")
			expect(idle[2].text):toBe("no simplification lane is running")
			expect(idle[2].move):toBe("brief one")
			expect(idle[2].broken):toBe(true)
			size.running = true
			expect(#Process.simplify(size)):toBe(1)
			size.running, size.lines = false, 190
			expect(#Process.simplify(size)):toBe(1)
		end)

		test.it("holds helpers while the burn rate is over what is left until the reset", function()
			local now = budget().time({ year = 2026, month = 1, day = 2, hour = 10, min = 30 })
			local within = Process.budget(line(2, 10, 61, 90) .. "\n" .. line(2, 2, 60, 98), now, budget())[1]
			expect(within.text):toBe("used 61%, burning 0.13%/h, allowed 0.43%/h")
			expect(within.broken):toBeNil()
			local over = Process.budget(line(2, 2, 50, 98) .. "\n" .. line(2, 10, 61, 90, "h left"), now, budget())[1]
			expect(over.text):toBe("over budget: used 61%, burning 1.38%/h, allowed 0.43%/h")
			expect(over.move):toBe("start no helper")
			expect(over.broken):toBe(true)
		end)

		test.it("measures the burn inside one reset window and inside the configured span", function()
			local now = budget().time({ year = 2026, month = 1, day = 3, hour = 11, min = 0 })
			local reset = line(2, 20, 95, 2) .. "\n" .. line(3, 2, 1, 166) .. "\n" .. line(3, 10, 3, 158)
			expect(Process.budget(reset, now, budget())[1].text):toBe("used 3%, burning 0.25%/h, allowed 0.61%/h")
			local old = line(1, 2, 1, 190) .. "\n" .. line(3, 2, 40, 166) .. "\n" .. line(3, 10, 44, 158)
			expect(Process.budget(old, now, budget())[1].text):toBe(
				"over budget: used 44%, burning 0.50%/h, allowed 0.35%/h"
			)
			local only = Process.budget(line(3, 10, 44, 0), now, budget())[1]
			expect(only.text):toBe("used 44%, burning 0.00%/h, allowed 56.00%/h")
		end)

		test.it("lists a budget nobody has read lately as broken and refuses a ledger without a reading", function()
			local now = budget().time({ year = 2026, month = 1, day = 2, hour = 10, min = 30 })
			local stale = Process.budget(line(2, 2, 50, 98) .. "\n- 2026-01-02 10:00 used 51%", now, budget())[1]
			expect(stale.text):toBe("budget not read for 8 hours")
			expect(stale.move):toBe("read the usage")
			expect(stale.broken):toBe(true)
			expect(pcall(Process.budget, "", now, budget())):toBe(false)
			expect(pcall(Process.budget, "- 2026-01-02 10:00 other 9%, 5 h to reset", now, budget())):toBe(false)
		end)

		test.it("escalates blockers that stay open past the threshold and uses ownerAction when provided", function()
			local blockers: { Process.Blocker } = {
				{ id = "fresh", summary = "still within grace", since = 2000 },
				{ id = "host-stall", summary = "slow launches", since = 0, ownerAction = "reboot host" },
				{ id = "gate-stuck", summary = "queue idle", since = 100 },
			}
			local items = Process.escalate(blockers, 3600, 1800, "notify owner")
			expect(#items):toBe(2)
			expect(items[1].text):toBe("blocker overdue (1.0h): host-stall - slow launches")
			expect(items[1].broken):toBe(true)
			expect(items[1].move):toBe("reboot host")
			expect(items[2].text):toBe("blocker overdue (58m): gate-stuck - queue idle")
			expect(items[2].move):toBe("notify owner")
			expect(pcall(Process.escalate, blockers, 3600, -1, "notify")):toBe(false)
		end)
	end)
end
