--!strict
local Double = require("./test-double")
local fs = require("@std/fs")
local spec = require("./spec")
local Queue = require("./lib/lane-operations")
local quota = require("./lib/lane-quota")
local Fixtures = require("./test-fixtures")
local lanePolicy = Fixtures.lanePolicy
local simulateProcesses = Fixtures.simulateProcesses
local laneHost = Fixtures.laneWorld
local quotaHarness = Fixtures.quotaHarness
local installSkill = Fixtures.installSkill
return spec(function(_, expect, describe, inDirectory)
	describe("configured lane operations", function()
		inDirectory(
			"launches only the secondary, holds its exhausted lanes for the native primary and resumes them after reset",
			"lane-operation",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				local live: { [number]: string } = {}
				local now = 1000
				local starts: { string } = {}
				local printed: { string } = {}
				local deps = laneHost("native-model", "native-light", printed, true)
				deps.now = function()
					return now
				end
				deps.secondary = quotaHarness()
				simulateProcesses(deps, live, function(argv, cwd)
					table.insert(starts, assert(cwd:match("([^/]+)$")) .. "/" .. argv[#argv])
				end)
				local policy = lanePolicy(1)
				local function tick()
					Queue.run(policy, "tick", repo, trees, deps)
				end
				local function brief(name: string, heavy: string)
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: " .. heavy .. "\ncap: 10m\nmodel: heavy\nWork.\n"
					)
				end
				brief("a", "yes")
				brief("b", "yes")
				brief("c", "no")
				tick()
				expect(starts):toEqual({ "a/extra-model", "c/extra-model" })
				live[11] = nil
				fs.writeStringToFile(root .. "/reports/a.log", "limit reached\nretry-after: 30")
				now += 10
				fs.writeStringToFile(root .. "/queue/d.txt", "editor: no\ncap: 10m\nmodel: light\nWork.\n")
				tick()
				expect(#starts):toBe(2)
				expect(fs.readFileToString(root .. "/extra-exhausted-until")):toBe("1040\n")
				expect(printed[#printed]):toBe(
					"WAITING for native native (extra exhausted until "
						.. os.date("%Y-%m-%d %H:%M", 1040)
						.. "): a (native-model, in place), d (native-light)"
				)
				table.clear(printed)
				Queue.run(policy, "status", repo, trees, deps)
				expect(table.concat(printed, "\n")):toContain("WAITING for native native (extra exhausted until")
				now = 1041
				tick()
				expect(starts):toEqual({ "a/extra-model", "c/extra-model", "a/extra-model", "d/extra-light" })
				expect(fs.readFileToString(root .. "/reports/a.resume")):toContain("original lane cap")
				fs.writeStringToFile(root .. "/extra-exhausted-until", "99999\n")
				live[14] = nil
				fs.writeStringToFile(root .. "/reports/d.txt", "Done.\n")
				now += 10
				tick()
				expect(fs.readFileToString(root .. "/extra-exhausted-until")):toBe("0\n")
				deps.executable = Double.returns(nil)
				brief("f", "no")
				tick()
				expect(printed[#printed]):toBe("WAITING for native native (extra is not installed): f (native-model)")
				deps.secondary = nil
				tick()
				expect(printed[#printed]):toBe("WAITING for native native (no secondary harness): f (native-model)")
				expect(#starts):toBe(4)
				expect(fs.readFileToString(root .. "/runs.tsv")).never:toContain("\tnative")
				local action, target, note = Queue.action({ "lanes", "continue", "d", "Retry the blocked step." })
				local function request()
					Queue.run(policy, action, repo, trees, deps, target, note)
				end
				live[14] = "14"
				deps.helpers = function(_: string): { [string]: boolean }
					return { d = false }
				end
				expect(pcall(request)):toBe(false)
				deps.helpers = function(_: string): { [string]: boolean }
					return {}
				end
				fs.removeDirectory(trees .. "/d")
				expect(pcall(request)):toBe(false)
				fs.createDirectory(trees .. "/d")
				fs.createDirectory(root .. "/land-queue")
				fs.writeStringToFile(root .. "/land-queue/results", "1-d\tLANDED d abc123\n")
				expect(pcall(request)):toBe(false)
				fs.remove(root .. "/land-queue/results")
				now += 3600
				table.clear(printed)
				request()
				expect(printed):toEqual({ "QUEUED continuation for d" })
				expect(fs.readFileToString(root .. "/runs.tsv")):toContain("\tcontinue\n")
				table.clear(printed)
				expect(pcall(request)):toBe(false)
				expect(#printed):toBe(0)
				expect(fs.readFileToString(root .. "/reports/d.1.txt")):toBe("Done.\n")
				tick()
				expect(printed[#printed]):toContain("d (native-light, in place)")
				now += 3600
				deps.secondary = {
					engine = "extra",
					models = { heavy = "h", medium = "mid", light = "s" },
					reportOnStdout = false,
					args = function(_, _, model: string)
						return { model }
					end,
					exhaustedUntil = Double.returns(nil),
				}
				deps.executable = function(name)
					return name
				end
				tick()
				expect(starts[5]):toBe("d/s")
				local input = fs.readFileToString(root .. "/reports/d.resume")
				expect(input):toContain("Retry the blocked step.")
				expect(input):toContain(os.date("!%Y-%m-%d %H:%M:%S UTC", now + 600))
			end
		)
		inDirectory(
			"relaunches a lane that dies at startup once, then leaves it for review",
			"lane-startup",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				fs.createDirectory(root .. "/reports", { makeParents = true })
				local live: { [number]: string } = {}
				local now = os.time()
				local starts: { string } = {}
				local deps = laneHost("native-model", "native-light", nil, true)
				deps.now = function()
					return now
				end
				deps.secondary = quotaHarness()
				simulateProcesses(deps, live, function(_argv, cwd)
					table.insert(starts, assert(cwd:match("([^/]+)$")))
				end)
				local policy = lanePolicy(1)
				local function tick()
					Queue.run(policy, "tick", repo, trees, deps)
				end
				fs.writeStringToFile(root .. "/queue/a.txt", "editor: no\ncap: 10m\nmodel: heavy\nWork.\n")
				tick()
				expect(starts):toEqual({ "a" })
				live[11] = nil
				fs.writeStringToFile(root .. "/reports/a.log", "error: unknown flag\n")
				now += 5
				tick()
				expect(starts):toEqual({ "a", "a" })
				live[12] = nil
				fs.writeStringToFile(root .. "/reports/a.log", "error: unknown flag\n")
				now += 5
				tick()
				tick()
				expect(starts):toEqual({ "a", "a" })
				now += 150
				fs.remove(root .. "/reports/a.log")
				deps.bootTime = function()
					return now - 1
				end
				tick()
				expect(starts):toEqual({ "a", "a", "a" })
				tick()
				expect(starts):toEqual({ "a", "a", "a" })
			end
		)
		inDirectory(
			"falls through to the next secondary harness when the first is exhausted or missing",
			"lane-fallthrough",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				fs.createDirectory(root .. "/reports", { makeParents = true })
				local live: { [number]: string } = {}
				local now = os.time()
				local launched: { string } = {}
				local printed: { string } = {}
				local installed: { [string]: boolean } = { first = true, second = true }
				local function harness(engine: string): Queue.Harness
					return {
						engine = engine,
						models = { heavy = engine .. "-model", medium = "mid", light = "light" },
						reportOnStdout = false,
						args = function(_, _, model: string)
							return { "--model", model }
						end,
						exhaustedUntil = quota({ "limit reached" }, {}, 600),
					}
				end
				local deps = laneHost("native-model", "native-light", printed)
				deps.now = function()
					return now
				end
				deps.secondaries = { harness("first"), harness("second") }
				deps.executable = function(name)
					return if installed[name] then name else nil
				end
				simulateProcesses(deps, live, function(argv, _cwd)
					table.insert(launched, argv[8])
				end)
				local policy = lanePolicy(1)
				local function tick()
					Queue.run(policy, "tick", repo, trees, deps)
				end
				fs.writeStringToFile(root .. "/queue/a.txt", "editor: no\ncap: 30m\nmodel: heavy\nWork.\n")
				tick()
				expect(launched):toEqual({ "first" })
				live[11] = nil
				fs.writeStringToFile(root .. "/reports/a.log", "error: limit reached\n")
				now += 30
				tick()
				expect(launched):toEqual({ "first", "second" })
				expect(assert(tonumber(fs.readFileToString(root .. "/first-exhausted-until"))) > now):toBe(true)
				expect(fs.exists(root .. "/second-exhausted-until")):toBe(false)
				installed.second = false
				fs.writeStringToFile(root .. "/queue/b.txt", "editor: no\ncap: 30m\nmodel: heavy\nWork.\n")
				Queue.run(policy, "status", repo, trees, deps)
				local waiting = ""
				for _, line in printed do
					if string.find(line, "WAITING", 1, true) then
						waiting = line
					end
				end
				expect(waiting):toContain("first exhausted until")
				expect(waiting):toContain("second is not installed")
				deps.secondaries = { harness("first"), harness("first") }
				expect(pcall(tick)):toBe(false)
				deps.secondaries = { harness("second") }
				deps.secondary = harness("first")
				expect(pcall(tick)):toBe(false)
			end
		)
		inDirectory("keeps objective lanes going on the secondary", "lane-objectives", function(repo)
			local root = repo .. "/ops"
			local trees = repo .. "/trees"
			fs.createDirectory(root .. "/queue", { makeParents = true })
			fs.writeStringToFile(repo .. "/BACKLOG.md", '<a name="speed"></a>\n')
			local live: { [number]: string } = {}
			local starts: { string } = {}
			local printed: { string } = {}
			local inputs: { string } = {}
			local deps = laneHost("m", "s", printed, true)
			deps.now = Double.returns(1000)
			deps.secondary = {
				engine = "extra",
				models = { heavy = "m", medium = "mid", light = "s" },
				reportOnStdout = true,
				args = function(): { string }
					return {}
				end,
				exhaustedUntil = quota({ "usage limit" }, {}, 600),
			}
			simulateProcesses(deps, live, function(argv, cwd)
				table.insert(starts, assert(cwd:match("([^/]+)$")))
				table.insert(inputs, argv[5])
			end)
			local policy = lanePolicy(1, 7200)
			policy.objectives = "BACKLOG.md"
			local function tick()
				Queue.run(policy, "tick", repo, trees, deps)
			end
			fs.writeStringToFile(
				root .. "/queue/fast-1.txt",
				"editor: no\ncap: 10m\nmodel: heavy\nobjective: speed\nWork.\n"
			)
			fs.writeStringToFile(
				root .. "/queue/odd.txt",
				"editor: no\ncap: 10m\nmodel: heavy\nobjective: missing\nWork.\n"
			)
			tick()
			expect(starts):toEqual({ "fast-1" })
			expect(fs.readFileToString(inputs[1])):toContain(root .. "/next/fast-1.txt")
			expect(table.concat(printed, "\n")):toContain("INVALID odd.txt")
			fs.createDirectory(root .. "/next")
			fs.writeStringToFile(
				root .. "/next/fast-1.txt",
				"editor: no\ncap: 10m\nmodel: heavy\nobjective: speed\nMore.\n"
			)
			tick()
			expect(fs.exists(root .. "/queue/fast-2.txt")):toBeFalsy()
			fs.createDirectory(root .. "/land-queue")
			fs.writeStringToFile(root .. "/land-queue/000000000001-fast-1.txt", "")
			tick()
			expect(fs.exists(root .. "/next/fast-1.txt")):toBeFalsy()
			expect(starts[2]):toBe("fast-2")
		end)
		inDirectory("passes the brief as the value of a harness's prompt flag", "lane-prompt-flag", function(repo)
			local root = repo .. "/ops"
			local trees = repo .. "/trees"
			fs.createDirectory(root .. "/queue", { makeParents = true })
			local live: { [number]: string } = {}
			local launched: { { string } } = {}
			local deps = laneHost("m", "s", nil, true)
			deps.now = Double.returns(1000)
			deps.secondary = {
				engine = "prompted",
				models = { heavy = "m", medium = "mid", light = "s" },
				reportOnStdout = true,
				promptFlag = "--print",
				args = function(_tree, _report, model: string)
					return { "--model", model }
				end,
				exhaustedUntil = quota({ "usage limit" }, {}, 600),
			}
			simulateProcesses(deps, live, function(argv, _cwd)
				table.insert(launched, argv)
			end, installSkill)
			local policy = lanePolicy(1, 7200)
			fs.writeStringToFile(root .. "/queue/asked.txt", "editor: no\ncap: 10m\nmodel: heavy\nWork the brief.\n")
			Queue.run(policy, "tick", repo, trees, deps)
			expect(#launched):toBe(1)
			local argv = launched[1]
			expect(argv[#argv - 3]):toBe("--model")
			expect(argv[#argv - 2]):toBe("m")
			expect(argv[#argv - 1]):toBe("--print")
			expect(argv[#argv]):toContain("Work the brief.")
			expect(argv[#argv]):toContain(
				"Installed package skills: drawing-design. Load the skill that matches the work."
			)
		end)
		inDirectory(
			"closes resources left by gone or idle lanes and counts live-lane resources against slots",
			"lane-orphans",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				local others = repo .. "/others"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				fs.createDirectory(root .. "/doing", { makeParents = true })
				for _, path in { trees .. "/idle", others .. "/manual", others .. "/kept" } do
					fs.createDirectory(path, { makeParents = true })
				end
				fs.writeStringToFile(root .. "/doing/manual.txt", "editor: yes\n")
				local signals: { string } = {}
				local starts: { string } = {}
				local alive: { [number]: string } = { [5] = "a", [6] = "b", [7] = "c", [8] = "d" }
				local protected: { string } = {}
				local deps = laneHost("m", "s", nil, true)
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
				deps.identity = function(id: number)
					return alive[id]
				end
				deps.run = function(argv: { string }, cwd: string)
					if argv[1] == "git" then
						fs.createDirectory(argv[#argv - 1], { makeParents = true })
						return ""
					end
					table.insert(starts, assert(cwd:match("([^/]+)$")))
					return "99"
				end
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
						alive[id] = nil
					end
					return true
				end
				local policy = lanePolicy(1, 7200)
				policy.owners = { roots = { others }, orphanAge = 1800, markers = "doing" }
				policy.grace = 3600
				fs.writeStringToFile(root .. "/queue/next.txt", "editor: yes\ncap: 10m\nmodel: heavy\nWork.\n")
				Queue.run(policy, "tick", repo, trees, deps)
				expect(signals):toEqual({ "TERM 5", "TERM 6", "KILL 6" })
				expect(protected):toEqual({ "recent" })
				expect(starts):toEqual({})
			end
		)
	end)
end)
