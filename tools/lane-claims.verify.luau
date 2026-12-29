--!strict
local Double = require("./test-double")
local Fixtures = require("./test-fixtures")
local Lanes = require("./test-lanes")
local spec = require("./spec")
local Queue = require("./lib/lane-operations")
local quota = require("./lib/lane-quota")
local fs = require("@std/fs")
return spec(function(_, expect, describe, inDirectory)
	local function modeled(name: string, argv: { string }): string
		return name .. "/" .. argv[#argv]
	end
	describe("configured lane operations", function()
		inDirectory(
			"launches only the secondary, holds its exhausted lanes for the native primary and resumes them after reset",
			"lane-operation",
			function(repo)
				local lane = Lanes.open(repo, 1, true)
				local clock, deps, printed, starts = lane.clock, lane.deps, lane.printed, lane.starts
				clock.now = 1000
				deps.secondary = Lanes.quotaHarness("extra", 60)
				lane.launch(modeled)
				lane.brief("a", { resource = "yes" })
				lane.brief("b", { resource = "yes" })
				lane.brief("c")
				lane.tick()
				expect(starts):toEqual({ "a/extra-model", "c/extra-model" })
				lane.live[11] = nil
				lane.put("reports/a.log", "limit reached\nretry-after: 30")
				clock.now += 10
				lane.brief("d", { model = "light" })
				lane.tick()
				expect(#starts):toBe(2)
				expect(lane.read("extra-exhausted-until")):toBe("1040\n")
				expect(printed[#printed]):toBe(
					"WAITING for native native (extra exhausted until "
						.. os.date("%Y-%m-%d %H:%M", 1040)
						.. "): a (native-model, in place), d (native-light)"
				)
				expect(lane.show("status")):toContain("WAITING for native native (extra exhausted until")
				clock.now = 1041
				lane.tick()
				expect(starts):toEqual({ "a/extra-model", "c/extra-model", "a/extra-model", "d/extra-light" })
				expect(lane.read("reports/a.resume")):toContain("original lane cap")
				lane.put("extra-exhausted-until", "99999\n")
				lane.live[14] = nil
				lane.put("reports/d.txt", "Done.\n")
				clock.now += 10
				lane.tick()
				expect(lane.read("extra-exhausted-until")):toBe("0\n")
				deps.executable = Double.returns(nil)
				lane.brief("f")
				lane.tick()
				expect(printed[#printed]):toBe("WAITING for native native (extra is not installed): f (native-model)")
				deps.secondary = nil
				lane.tick()
				expect(printed[#printed]):toBe("WAITING for native native (no secondary harness): f (native-model)")
				expect(#starts):toBe(4)
				expect(lane.read("runs.tsv")).never:toContain("\tnative")
				local action, target, note = Queue.action({ "lanes", "continue", "d", "Retry the blocked step." })
				lane.live[14] = "14"
				deps.helpers = function(_: string): { [string]: boolean }
					return { d = false }
				end
				lane.refused(action, target, note)
				deps.helpers = function(_: string): { [string]: boolean }
					return {}
				end
				fs.removeDirectory(lane.trees .. "/d")
				lane.refused(action, target, note)
				fs.createDirectory(lane.trees .. "/d")
				local results = lane.put("land-queue/results", "1-d\tLANDED d abc123\n")
				lane.refused(action, target, note)
				fs.remove(results)
				clock.now += 3600
				expect(lane.show(action, target, note)):toBe("QUEUED continuation for d")
				expect(lane.read("runs.tsv")):toContain("\tcontinue\n")
				table.clear(printed)
				lane.refused(action, target, note)
				expect(#printed):toBe(0)
				expect(lane.read("reports/d.1.txt")):toBe("Done.\n")
				lane.tick()
				expect(printed[#printed]):toContain("d (native-light, in place)")
				clock.now += 3600
				deps.secondary = Lanes.harness("extra")
				deps.executable = function(name)
					return name
				end
				lane.tick()
				expect(starts[5]):toBe("d/s")
				Fixtures.expectContains(
					lane.read("reports/d.resume"),
					"Retry the blocked step.",
					os.date("!%Y-%m-%d %H:%M:%S UTC", clock.now + 600)
				)
			end
		)
		inDirectory(
			"relaunches a lane that dies at startup once, then leaves it for review",
			"lane-startup",
			function(repo)
				local lane = Lanes.open(repo, 1, true)
				local clock, starts = lane.clock, lane.starts
				clock.now = os.time()
				lane.deps.secondary = Lanes.quotaHarness("extra", 60)
				lane.launch()
				lane.brief("a")
				lane.tick()
				expect(starts):toEqual({ "a" })
				lane.live[11] = nil
				lane.put("reports/a.log", "error: unknown flag\n")
				clock.now += 5
				lane.tick()
				expect(starts):toEqual({ "a", "a" })
				lane.live[12] = nil
				local log = lane.put("reports/a.log", "error: unknown flag\n")
				clock.now += 5
				lane.tick()
				lane.tick()
				expect(starts):toEqual({ "a", "a" })
				clock.now += 150
				fs.remove(log)
				lane.deps.bootTime = function()
					return clock.now - 1
				end
				lane.tick()
				expect(starts):toEqual({ "a", "a", "a" })
				lane.tick()
				expect(starts):toEqual({ "a", "a", "a" })
			end
		)
		inDirectory(
			"falls through to the next secondary harness when the first is exhausted or missing",
			"lane-fallthrough",
			function(repo)
				local lane = Lanes.open(repo, 1)
				local installed: { [string]: boolean } = { first = true, second = true }
				local first, second = Lanes.quotaHarness("first", 600), Lanes.quotaHarness("second", 600)
				lane.clock.now = os.time()
				lane.deps.secondaries = { first, second }
				lane.deps.executable = function(name)
					return if installed[name] then name else nil
				end
				lane.launch(function(_, argv)
					return argv[8]
				end)
				lane.brief("a", { cap = "30m" })
				lane.tick()
				expect(lane.starts):toEqual({ "first" })
				lane.live[11] = nil
				lane.put("reports/a.log", "error: limit reached\n")
				lane.clock.now += 30
				lane.tick()
				expect(lane.starts):toEqual({ "first", "second" })
				expect(assert(tonumber(lane.read("first-exhausted-until"))) > lane.clock.now):toBe(true)
				expect(lane.has("second-exhausted-until")):toBe(false)
				installed.second = false
				lane.brief("b", { cap = "30m" })
				lane.run("status")
				local waiting = ""
				for _, line in lane.printed do
					if string.find(line, "WAITING", 1, true) then
						waiting = line
					end
				end
				Fixtures.expectContains(waiting, "first exhausted until", "second is not installed")
				lane.deps.secondaries = { first, Lanes.quotaHarness("first", 600) }
				lane.refused("tick")
				lane.deps.secondaries = { second }
				lane.deps.secondary = first
				lane.refused("tick")
			end
		)
		inDirectory("keeps objective lanes going on the secondary", "lane-objectives", function(repo)
			fs.writeStringToFile(repo .. "/BACKLOG.md", '<a name="speed"></a>\n')
			local lane = Lanes.open(repo, 1, true)
			local inputs: { string } = {}
			local secondary = Lanes.harness("extra")
			secondary.reportOnStdout = true
			secondary.exhaustedUntil = quota({ "usage limit" }, {}, 600)
			lane.deps.secondary = secondary
			lane.launch(function(name, argv)
				table.insert(inputs, argv[5])
				return name
			end)
			lane.policy.objectives = "BACKLOG.md"
			lane.brief("fast-1", { extra = "objective: speed\n" })
			lane.brief("odd", { extra = "objective: missing\n" })
			expect(lane.show("tick")):toContain("INVALID odd.txt")
			expect(lane.starts):toEqual({ "fast-1" })
			expect(fs.readFileToString(inputs[1])):toContain(lane.root .. "/next/fast-1.txt")
			lane.put("next/fast-1.txt", Lanes.brief({ extra = "objective: speed\nMore.\n" }))
			lane.tick()
			expect(lane.has("queue/fast-2.txt")):toBeFalsy()
			lane.put("land-queue/000000000001-fast-1.txt", "")
			lane.tick()
			expect(lane.has("next/fast-1.txt")):toBeFalsy()
			expect(lane.starts[2]):toBe("fast-2")
		end)
		inDirectory("passes the brief as the value of a harness's prompt flag", "lane-prompt-flag", function(repo)
			local lane = Lanes.open(repo, 1, true)
			local launched: { { string } } = {}
			local secondary = Lanes.harness("prompted")
			secondary.reportOnStdout = true
			secondary.promptFlag = "--print"
			secondary.exhaustedUntil = quota({ "usage limit" }, {}, 600)
			lane.deps.secondary = secondary
			lane.launch(function(name, argv)
				table.insert(launched, argv)
				return name
			end, Lanes.installSkill)
			lane.brief("asked", { extra = "Work the brief.\n" })
			lane.tick()
			expect(#launched):toBe(1)
			local argv = launched[1]
			expect(argv[#argv - 3]):toBe("--model")
			expect(argv[#argv - 2]):toBe("m")
			expect(argv[#argv - 1]):toBe("--print")
			Fixtures.expectContains(
				argv[#argv],
				"Work the brief.",
				"Installed package skills: drawing-design. Load the skill that matches the work."
			)
		end)
		inDirectory(
			"closes resources left by gone or idle lanes and counts live-lane resources against slots",
			"lane-orphans",
			function(repo)
				local lane = Lanes.open(repo, 1, true)
				local deps, live, trees = lane.deps, lane.live, lane.trees
				local others = repo .. "/others"
				Lanes.directories(trees .. "/idle", others .. "/manual", others .. "/kept")
				lane.put("doing/manual.txt", "editor: yes\n")
				live[5], live[6], live[7], live[8] = "a", "b", "c", "d"
				local signals: { string } = {}
				local protected: { string } = {}
				deps.hygiene = function(_, active)
					for _, name in { "idle", "recent", "nested/recent" } do
						if active(name) then
							table.insert(protected, name)
						end
					end
				end
				deps.created = function(path: string)
					return if path:find("recent", 1, true) then 4000 else 100
				end
				lane.launch()
				deps.resources = function(): { Queue.ResourceProcess }
					return {
						{ pid = 5, age = 4000, path = trees .. "/gone/place.file" },
						{ pid = 6, age = 4000, path = trees .. "/idle/place.file" },
						{ pid = 7, age = 4000, path = others .. "/manual/place.file" },
						{ pid = 8, age = 10, path = trees .. "/young/place.file" },
						{ pid = 9, age = 4000 },
					}
				end
				deps.signal = function(id: number, signal: string)
					table.insert(signals, signal .. " " .. id)
					if signal == "TERM" and id == 5 then
						live[id] = nil
					end
					return true
				end
				lane.policy.owners = { roots = { others }, orphanAge = 1800, markers = "doing" }
				lane.policy.grace = 3600
				lane.brief("next", { resource = "yes" })
				lane.tick()
				expect(signals):toEqual({ "TERM 5", "TERM 6", "KILL 6" })
				expect(protected):toEqual({ "recent" })
				expect(lane.starts):toEqual({})
			end
		)
	end)
end)
