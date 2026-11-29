--!strict
local fs = require("@std/fs")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Queue = require("./lib/lane-operations")
local LandQueue = require("./lib/land-queue")
local process = require("@std/process")
local quota = require("./lib/lane-quota")
local verdict = require("./lib/release-verdict")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("configured lane operations", function()
		test.it("starts the configured landing after its durable owner is recorded", function()
			Temporary.run(Temporary.root(), "landing-host", function(dir)
				local worker: Queue.Harness = {
					engine = "native",
					models = { heavy = "default", light = "small" },
					reportOnStdout = true,
					args = function()
						return {}
					end,
					exhaustedUntil = function()
						return nil
					end,
				}
				local host = Queue.host({
					primary = worker,
					peers = { helpers = {}, resources = {} },
					executable = function()
						return nil
					end,
					landCommand = {
						"/bin/sh",
						"-c",
						[[test "$1" = -- && test "$3" = 'ready $ (now)' && printf 'LANDED %s abc123\n' "$2" && echo done >complete]],
						"fixture",
					},
				})
				LandQueue.enqueue(dir, "ready", "ready $ (now)")
				local message = ""
				assert(process.run({ "mkfifo", dir .. "/complete" }).ok)
				local function report(line: string)
					message = line
				end
				LandQueue.drain(dir, dir, host.land, report, host.identity)
				local completed = process.run({ "cat", dir .. "/complete" }, { timeout = 15 })
				test.expect(completed.stdout):toBe("done\n")
				LandQueue.drain(dir, dir, host.land, report, function()
					return nil
				end)
				test.expect(message):toContain("LANDED ready abc123")
				test.expect(LandQueue.held(dir).ready):toBeFalsy()
				return true
			end)
		end)

		test.it("sizes lane caps in minutes or hours within the configured bounds", function()
			local caps: Queue.Caps = { minimum = 900, maximum = 172800, open = 1209600 }
			test.expect(Queue.capSeconds(caps, "15m")):toBe(900)
			test.expect(Queue.capSeconds(caps, "48h")):toBe(172800)
			test.expect(Queue.capSeconds(caps, "none")):toBe(1209600)
			test.expect(Queue.capSeconds(caps, "10m")):toBe(nil)
			test.expect(Queue.capSeconds(caps, "49h")):toBe(nil)
			test.expect(Queue.capSeconds(caps, "2d")):toBe(nil)
			test.expect(Queue.capSeconds({ minimum = 900, maximum = 3600 }, "none")):toBe(nil)
			test.expect(Queue.capRule(caps))
				:toBe("use one cap: <minutes>m or <hours>h between 15m and 48h, or cap: none")
		end)

		test.it("starts ranked judge findings ahead of other held briefs", function()
			Temporary.run(Temporary.root(), "lane-ranks", function(repo)
				local root = repo .. "/ops"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				local starts: { string } = {}
				local printed: { string } = {}
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return 100
					end,
					hygiene = function() end,
					identity = function()
						return "live"
					end,
					helpers = function()
						return {}
					end,
					primary = {
						engine = "native",
						models = { heavy = "m", light = "s" },
						reportOnStdout = false,
						args = function()
							return {}
						end,
						exhaustedUntil = function()
							return nil
						end,
					},
					executable = function(name)
						return name
					end,
					print = function(line)
						table.insert(printed, line)
					end,
					run = function(argv, cwd)
						if argv[1] == "git" then
							fs.createDirectory(argv[#argv - 1], { makeParents = true })
							return ""
						end
						table.insert(starts, assert(cwd:match("([^/]+)$")))
						return tostring(#starts + 1)
					end,
				}
				local policy: Queue.Policy = {
					stateDir = "ops",
					resource = "editor",
					slots = function()
						return 2
					end,
					caps = { minimum = 60, maximum = 3600 },
					main = "trunk",
					branchPrefix = "work/",
				}
				local headers: { [string]: string } = { a = "", b = "rank: 2\n", c = "rank: 1\n", d = "rank: 0\n" }
				for name, header in headers do
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: yes\ncap: 1h\n" .. header .. "Work.\n"
					)
				end
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(starts):toEqual({ "c", "b" })
				test.expect(table.concat(printed, "\n")):toContain("INVALID d.txt: use one rank")
				return true
			end)
		end)

		test.it(
			"accepts only a finished release verdict bound to the released version with every required check",
			function()
				local release = { target = "site", version = "7", commit = "abc" }
				local passing = {
					state = "done",
					ok = true,
					target = "site",
					version = "7",
					commit = "abc",
					checks = { { name = "login", ok = true, detail = "" } },
				}
				test.expect(verdict(release, passing, { "login" })):toBe(nil)
				test.expect(verdict(release, nil, {})):toBe("verdict_invalid")
				test.expect(verdict(release, passing, { "checkout" })):toBe("verdict_check_missing:checkout")
				local stale = table.clone(passing)
				stale.version = "6"
				test.expect(verdict(release, stale, {})):toBe("verdict_unbound")
				local running = table.clone(passing)
				running.state = "running"
				test.expect(verdict(release, running, {})):toBe("verdict_running")
				local failed = table.clone(passing)
				failed.checks = { { name = "login", ok = false, detail = "timeout" } }
				test.expect(verdict(release, failed, {})):toBe("verdict_failed:login:timeout")
			end
		)

		test.it("keeps a reset printed for the current local minute on the same day", function()
			local reset = 1795788000
			local detect = quota({ "^capacity reached" }, {}, 3600)
			local diagnostic = "capacity reached. Try again at " .. os.date("%I:%M %p", reset)
			test.expect(detect(diagnostic, reset + 29)):toBe(reset)
		end)

		test.it("resumes an exhausted worker in place and dispatches the secondary again after reset", function()
			Temporary.run(Temporary.root(), "lane-operation", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				local live: { [number]: string } = {}
				local now, pid = 1000, 10
				local starts: { string } = {}
				local function harness(engine: string): Queue.Harness
					return {
						engine = engine,
						models = { heavy = engine .. "-model", light = engine .. "-light" },
						reportOnStdout = false,
						args = function(_, _, model)
							return { "--model", model }
						end,
						exhaustedUntil = quota({ "limit reached" }, {}, 60),
					}
				end
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return now
					end,
					hygiene = function() end,
					identity = function(id)
						return live[id]
					end,
					helpers = function()
						return {}
					end,
					primary = harness("native"),
					secondary = harness("extra"),
					executable = function(name)
						return name
					end,
					print = function() end,
					run = function(argv, cwd)
						if argv[1] == "git" then
							fs.createDirectory(argv[#argv - 1], { makeParents = true })
							return ""
						end
						table.insert(starts, assert(cwd:match("([^/]+)$")) .. "/" .. argv[#argv])
						pid += 1
						live[pid] = tostring(pid)
						return tostring(pid)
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
				local function tick()
					Queue.run(policy, "tick", repo, trees, deps)
				end
				local function brief(name: string, heavy: string)
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: " .. heavy .. "\ncap: 1m\nWork.\n"
					)
				end
				brief("a", "yes")
				brief("b", "yes")
				brief("c", "no")
				tick()
				test.expect(starts):toEqual({ "a/extra-model", "c/extra-model" })
				live[11] = nil
				fs.writeStringToFile(root .. "/reports/a.log", "limit reached\nretry-after: 30")
				now += 10
				fs.writeStringToFile(root .. "/queue/d.txt", "editor: no\ncap: 1m\nmodel: light\nWork.\n")
				tick()
				test.expect(starts):toEqual({ "a/extra-model", "c/extra-model", "a/native-model", "d/native-light" })
				test.expect(fs.readFileToString(root .. "/reports/a.resume")):toContain("original lane cap")
				test.expect(fs.readFileToString(root .. "/extra-exhausted-until")):toBe("1040\n")
				now = 1061
				brief("e", "no")
				tick()
				test.expect(starts[5]):toBe("e/extra-model")
				test.expect(fs.readFileToString(root .. "/runs.tsv")):toContain("\tover the cap\tnative")
				deps.executable = function(name)
					return if name == "native" then name else nil
				end
				brief("f", "no")
				tick()
				test.expect(starts[6]):toBe("f/native-model")
				deps.secondary = nil
				brief("g", "no")
				tick()
				test.expect(starts[7]):toBe("g/native-model")
				return true
			end)
		end)

		test.it(
			"holds starts through a primary outage, requeues the unworked lane and keeps objective lanes going",
			function()
				Temporary.run(Temporary.root(), "lane-outage", function(repo)
					local root = repo .. "/ops"
					local trees = repo .. "/trees"
					fs.createDirectory(root .. "/queue", { makeParents = true })
					fs.writeStringToFile(repo .. "/BACKLOG.md", '<a name="speed"></a>\n')
					local live: { [number]: string } = {}
					local now, pid = 1000, 10
					local starts: { string } = {}
					local printed: { string } = {}
					local inputs: { string } = {}
					local primary: Queue.Harness = {
						engine = "native",
						models = { heavy = "native-model", light = "native-light" },
						reportOnStdout = false,
						args = function(_, _, model)
							return { "--model", model }
						end,
						exhaustedUntil = quota({ "usage limit" }, {}, 600),
					}
					local deps: Queue.Deps = {
						land = function()
							error("unexpected landing")
						end,
						now = function()
							return now
						end,
						hygiene = function() end,
						identity = function(id)
							return live[id]
						end,
						helpers = function()
							return {}
						end,
						primary = primary,
						executable = function(name)
							return name
						end,
						print = function(line)
							table.insert(printed, line)
						end,
						run = function(argv, cwd)
							if argv[1] == "git" and argv[2] == "worktree" and argv[3] == "add" then
								fs.createDirectory(argv[#argv - 1], { makeParents = true })
								return ""
							elseif argv[1] == "git" and argv[2] == "worktree" and argv[3] == "remove" then
								fs.removeDirectory(argv[#argv], { recursive = true })
								return ""
							elseif argv[1] == "git" and argv[2] == "rev-list" then
								return "0\n"
							elseif argv[1] == "git" then
								return ""
							end
							table.insert(starts, assert(cwd:match("([^/]+)$")))
							table.insert(inputs, argv[5])
							pid += 1
							live[pid] = tostring(pid)
							return tostring(pid)
						end,
					}
					local policy: Queue.Policy = {
						stateDir = "ops",
						resource = "editor",
						slots = function()
							return 1
						end,
						caps = { minimum = 60, maximum = 3600, open = 7200 },
						main = "trunk",
						branchPrefix = "work/",
						objectives = "BACKLOG.md",
					}
					local function tick()
						Queue.run(policy, "tick", repo, trees, deps)
					end
					fs.writeStringToFile(root .. "/queue/fast-1.txt", "editor: no\ncap: 10m\nobjective: speed\nWork.\n")
					fs.writeStringToFile(root .. "/queue/odd.txt", "editor: no\ncap: 10m\nobjective: missing\nWork.\n")
					tick()
					test.expect(starts):toEqual({ "fast-1" })
					test.expect(fs.readFileToString(inputs[1])):toContain(root .. "/next/fast-1.txt")
					test.expect(table.concat(printed, "\n")):toContain("INVALID odd.txt")
					live[11] = nil
					fs.writeStringToFile(root .. "/reports/fast-1.log", "Error: usage limit reached\n")
					now += 30
					tick()
					test.expect(fs.exists(trees .. "/fast-1")):toBeFalsy()
					test.expect(table.concat(printed, "\n")):toContain("fast-1\trequeued after harness exhaustion")
					test.expect(printed[#printed]):toContain("ENGINE OUTAGE until")
					test.expect(#starts):toBe(1)
					now += 600
					tick()
					test.expect(table.concat(printed, "\n")):toContain("ENGINE OUTAGE over")
					test.expect(starts):toEqual({ "fast-1", "fast-1" })
					fs.createDirectory(root .. "/next")
					fs.writeStringToFile(root .. "/next/fast-1.txt", "editor: no\ncap: 10m\nobjective: speed\nMore.\n")
					tick()
					test.expect(fs.exists(root .. "/queue/fast-2.txt")):toBeFalsy()
					fs.createDirectory(root .. "/land-queue")
					fs.writeStringToFile(root .. "/land-queue/000000000001-fast-1.txt", "")
					tick()
					test.expect(fs.exists(root .. "/next/fast-1.txt")):toBeFalsy()
					test.expect(starts[3]):toBe("fast-2")
					return true
				end)
			end
		)

		test.it("closes resources left by gone or idle lanes and counts live-lane resources against slots", function()
			Temporary.run(Temporary.root(), "lane-orphans", function(repo)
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
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return 5000
					end,
					hygiene = function(_, active)
						for _, name in { "idle", "recent", "nested/recent" } do
							if active(name) then
								table.insert(protected, name)
							end
						end
					end,
					created = function(path)
						return if path:find("recent", 1, true) then 4000 else 100
					end,
					identity = function(id)
						return alive[id]
					end,
					helpers = function()
						return {}
					end,
					primary = {
						engine = "native",
						models = { heavy = "m", light = "s" },
						reportOnStdout = false,
						args = function()
							return {}
						end,
						exhaustedUntil = function()
							return nil
						end,
					},
					executable = function(name)
						return name
					end,
					print = function() end,
					run = function(argv, cwd)
						if argv[1] == "git" then
							fs.createDirectory(argv[#argv - 1], { makeParents = true })
							return ""
						end
						table.insert(starts, assert(cwd:match("([^/]+)$")))
						return "99"
					end,
					resources = function()
						return {
							{ pid = 5, age = 4000, path = trees .. "/gone/place.file" },
							{ pid = 6, age = 4000, path = trees .. "/idle/place.file" },
							{ pid = 7, age = 4000, path = others .. "/manual/place.file" },
							{ pid = 8, age = 10, path = trees .. "/young/place.file" },
							{ pid = 9, age = 4000 },
						}
					end,
					signal = function(id, signal)
						table.insert(signals, signal .. " " .. id)
						if signal == "TERM" and id == 5 then
							alive[id] = nil
						end
						return true
					end,
				}
				local policy: Queue.Policy = {
					stateDir = "ops",
					resource = "editor",
					slots = function()
						return 1
					end,
					caps = { minimum = 60, maximum = 3600, open = 7200 },
					main = "trunk",
					branchPrefix = "work/",
					owners = { roots = { others }, orphanAge = 1800, markers = "doing" },
					grace = 3600,
				}
				fs.writeStringToFile(root .. "/queue/next.txt", "editor: yes\ncap: 10m\nWork.\n")
				Queue.run(policy, "tick", repo, trees, deps)
				test.expect(signals):toEqual({ "TERM 5", "TERM 6", "KILL 6" })
				test.expect(protected):toEqual({ "recent" })
				test.expect(starts):toEqual({})
				return true
			end)
		end)
	end)
end
