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
		test.it("delivers changes between calls before polling again", function()
			Temporary.run(Temporary.root(), "wait", function(root)
				local waitForLane = require("./lib/lane-wait")
				fs.createDirectory(root .. "/reports")
				fs.createDirectory(root .. "/next")
				fs.createDirectory(root .. "/land-queue")
				local lines = {}
				local function emit(line: string)
					table.insert(lines, line)
				end
				local function unexpected(_: number): ()
					error("missed existing change")
				end
				fs.writeStringToFile(root .. "/reports/a.txt", "one")
				waitForLane(root, unexpected, emit)
				fs.writeStringToFile(root .. "/reports/a.txt", "two")
				fs.writeStringToFile(root .. "/next/b.txt", "follow up")
				fs.writeStringToFile(root .. "/runs.tsv", "a\tno\t60\t1\t-\t-\treported\tnative\tcontinue\n")
				waitForLane(root, unexpected, emit)
				local polls = 0
				waitForLane(root, function()
					polls += 1
					assert(polls == 1)
					fs.writeStringToFile(root .. "/land-queue/results", "LANDED b")
				end, emit)
				test.expect(table.concat(lines, "\n")):toBe(
					"reports/a.txt\tone\ncontinue/a\tcontinuation queued\nnext/b.txt\tfollow up\nreports/a.txt\ttwo\nland-queue/results\tLANDED b"
				)
				return true
			end)
		end)

		test.it("starts the configured landing after its durable owner is recorded", function()
			Temporary.run(Temporary.root(), "landing-host", function(dir)
				local host = Queue.host({
					primary = {
						engine = "native",
						models = { heavy = "default", medium = "mid", light = "small" },
						native = true,
					},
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

		test.it("reads a lane branch's tip and its commits ahead of the trunk through the standard host", function()
			Temporary.run(Temporary.root(), "lane-branch-host", function(repo)
				local function git(...: string): string
					local result = process.run({ "git", ... }, { cwd = repo })
					assert(result.ok, result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				git("init", "-q", "-b", "trunk")
				git("config", "user.name", "Fixture")
				git("config", "user.email", "fixture@example.invalid")
				git("commit", "-q", "--allow-empty", "-m", "base")
				git("switch", "-q", "-c", "work/lane")
				git("commit", "-q", "--allow-empty", "-m", "one")
				git("commit", "-q", "--allow-empty", "-m", "two")
				local host = Queue.host({
					primary = {
						engine = "native",
						models = { heavy = "default", medium = "mid", light = "small" },
						native = true,
					},
					peers = { helpers = {}, resources = {} },
					executable = function()
						return nil
					end,
					landCommand = { "true" },
				})
				test.expect(assert(host.ahead)(repo, "work/lane", "trunk")):toBe(2)
				test.expect(assert(host.ahead)(repo, "work/missing", "trunk")):toBeNil()
				test.expect(assert(host.revision)(repo, "refs/heads/work/lane")):toBe(git("rev-parse", "HEAD"))
				test.expect(assert(host.revision)(repo, "refs/heads/work/missing")):toBeNil()
				return true
			end)
		end)

		test.it("warns at admit when a lane's branch is based on another lane's branch instead of the trunk", function()
			Temporary.run(Temporary.root(), "lane-stacked", function(repo)
				local function git(...: string): string
					local result = process.run({ "git", ... }, { cwd = repo })
					assert(result.ok, result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				git("init", "-q", "-b", "trunk")
				git("config", "user.name", "Fixture")
				git("config", "user.email", "fixture@example.invalid")
				git("commit", "-q", "--allow-empty", "-m", "base")
				git("switch", "-q", "-c", "work/first")
				git("commit", "-q", "--allow-empty", "-m", "first")
				git("switch", "-q", "-c", "work/second")
				git("commit", "-q", "--allow-empty", "-m", "second")
				git("branch", "work/twin")
				git("switch", "-q", "trunk")
				git("switch", "-q", "-c", "work/solo")
				git("commit", "-q", "--allow-empty", "-m", "solo")
				git("branch", "work/empty", "trunk")
				local host = Queue.host({
					primary = {
						engine = "native",
						models = { heavy = "default", medium = "mid", light = "small" },
						native = true,
					},
					peers = { helpers = {}, resources = {} },
					executable = function()
						return nil
					end,
					landCommand = { "true" },
				})
				local stacked = assert(host.stacked)
				test.expect(stacked(repo, "work/second", "trunk", "work/")):toEqual({ "first" })
				test.expect(stacked(repo, "work/first", "trunk", "work/")):toEqual({})
				test.expect(stacked(repo, "work/solo", "trunk", "work/")):toEqual({})
				test.expect(stacked(repo, "work/empty", "trunk", "work/")):toEqual({})
				test.expect(stacked(repo, "work/missing", "trunk", "work/")):toEqual({})
				local printed: { string } = {}
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return 5000
					end,
					hygiene = function() end,
					identity = function()
						return nil
					end,
					helpers = function(): { [string]: boolean }
						return {}
					end,
					primary = {
						engine = "native",
						models = { heavy = "h", medium = "mid", light = "s" },
						native = true,
					},
					executable = function()
						return nil
					end,
					print = function(line)
						table.insert(printed, line)
					end,
					run = function()
						error("unexpected command")
					end,
					stacked = host.stacked,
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
				fs.createDirectory(repo .. "/ops/queue", { makeParents = true })
				for _, name in { "second", "solo" } do
					fs.writeStringToFile(
						repo .. "/ops/queue/" .. name .. ".txt",
						"editor: no\ncap: 10m\nmodel: heavy\nWork.\n"
					)
					Queue.run(policy, "admit", repo, repo .. "/trees", deps, repo .. "/ops/queue/" .. name .. ".txt")
				end
				test.expect(printed):toEqual({
					"WARN second is based on lane first, not trunk; it cannot land until they do, so restack it onto trunk first",
				})
				return true
			end)
		end)

		test.it("queues a continuation once when a landing fails on a rebase conflict and the lane is clean", function()
			Temporary.run(Temporary.root(), "lane-restack", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				local conflict = "FAIL %s: git rebase --onto abc def: error: could not apply 123abc... change"
				local failure = ""
				local dirty = false
				local printed: { string } = {}
				fs.createDirectory(root .. "/queue", { makeParents = true })
				fs.createDirectory(root .. "/reports", { makeParents = true })
				for _, name in { "clean", "dirty", "plain" } do
					fs.createDirectory(trees .. "/" .. name, { makeParents = true })
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: no\ncap: 10m\nmodel: light\nWork.\n"
					)
					fs.writeStringToFile(root .. "/reports/" .. name .. ".txt", "Verdict: ready\n")
				end
				local deps: Queue.Deps = {
					land = function(_, entries)
						return failure:format(entries[1].name)
					end,
					now = function()
						return 5000
					end,
					hygiene = function() end,
					identity = function()
						return nil
					end,
					helpers = function(): { [string]: boolean }
						return {}
					end,
					primary = {
						engine = "native",
						models = { heavy = "h", medium = "mid", light = "s" },
						native = true,
					},
					executable = function()
						return nil
					end,
					print = function(line)
						table.insert(printed, line)
					end,
					run = function(argv, cwd)
						test.expect(argv[2]):toBe("status")
						return if dirty and cwd:find("/dirty", 1, true) then " M file\n" else ""
					end,
				}
				local policy: Queue.Policy = {
					stateDir = "ops",
					resource = "editor",
					slots = function()
						return 0
					end,
					caps = { minimum = 60, maximum = 3600 },
					main = "trunk",
					branchPrefix = "work/",
					restack = {
						note = "Rebase onto trunk, keep both sides' intent, rerun your checks and write your report. The reviewer enqueues after review.",
					},
				}
				local function land(name: string, text: string)
					failure = text
					LandQueue.enqueue(root .. "/land-queue", name, "publish the change")
					Queue.run(policy, "tick", repo, trees, deps)
				end
				fs.createDirectory(root .. "/land-queue", { makeParents = true })
				land("plain", "FAIL %s: check failed")
				test.expect(table.concat(printed, "\n")).never:toContain("RESTACK")
				test.expect(fs.exists(root .. "/reports/plain.txt")):toBe(true)
				dirty = true
				land("dirty", conflict)
				test.expect(table.concat(printed, "\n"))
					:toContain("HELD dirty: landing hit a rebase conflict and its worktree has changes")
				test.expect(fs.exists(root .. "/reports/dirty.txt")):toBe(true)
				land("clean", conflict)
				test.expect(table.concat(printed, "\n")):toContain("RESTACK clean: landing hit a rebase conflict")
				test.expect(fs.exists(root .. "/reports/clean.txt")):toBe(false)
				test.expect(fs.readFileToString(root .. "/reports/clean.1.txt")):toBe("Verdict: ready\n")
				test.expect(fs.readFileToString(root .. "/queue/clean.txt"))
					:toContain("Operator note: Rebase onto trunk")
				test.expect(fs.readFileToString(root .. "/queue/clean.txt"))
					:toContain('Keep the release reason in your report for the reviewer: "publish the change".')
				printed = {}
				fs.writeStringToFile(root .. "/reports/clean.txt", "Verdict: ready\n")
				land("clean", conflict)
				test.expect(table.concat(printed, "\n")):toContain("FAIL clean git rebase")
				test.expect(table.concat(printed, "\n")).never:toContain("RESTACK")
				test.expect(fs.exists(root .. "/reports/clean.txt")):toBe(true)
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
						models = { heavy = "m", medium = "mid", light = "s" },
						native = true,
					},
					secondary = {
						engine = "extra",
						models = { heavy = "m", medium = "mid", light = "s" },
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
					checkBrief = function(body)
						return if body:find("Shards: nope", 1, true) then "unknown shard nope" else nil
					end,
				}
				local headers: { [string]: string } =
					{ a = "", b = "rank: 2\n", c = "rank: 1\n", d = "rank: 0\n", g = "Shards: nope\n" }
				for name, header in headers do
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: yes\ncap: 1h\nmodel: heavy\n" .. header .. "Work.\n"
					)
				end
				policy.memory = { minimumBytes = 4, maximumSwap = 0.7 }
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(#starts):toBe(0)
				test.expect(table.concat(printed, "\n")):toContain("host memory unknown")
				local sample: Queue.Memory = { availableBytes = 8, swapFraction = 0.71 }
				deps.memory = function(): Queue.Memory?
					return sample
				end
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(#starts):toBe(0)
				test.expect(table.concat(printed, "\n")):toContain("swap 71.0%")
				sample.swapFraction = 0.7
				sample.availableBytes = 3
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(#starts):toBe(0)
				test.expect(table.concat(printed, "\n")):toContain("available memory 3 bytes below 4")
				policy.resourceKeys = function(body: string): { string }
					return { if body:find("rank: 2", 1, true) then "second" else "first" }
				end
				local owners: { [string]: string } = { first = "session", second = "session" }
				policy.owners = { roots = {}, markers = "doing", nativeClaims = true, orphanAge = 3600 }
				deps.resourceInventory = function(): ({ [string]: boolean }, { [string]: string })
					return { first = true, second = true }, owners
				end
				sample.availableBytes = 4
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(#starts):toBe(0)
				test.expect(table.concat(printed, "\n")):toContain("HELD c: first held by session")
				table.clear(owners)
				Queue.run(policy, "mode", repo, repo .. "/trees", deps)
				test.expect(printed[#printed]):toBe("delegated")
				Queue.run(policy, "mode", repo, repo .. "/trees", deps, "solo")
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(#starts):toBe(0)
				test.expect(table.concat(printed, "\n")):toContain("claim directly")
				Queue.run(policy, "claim", repo, repo .. "/trees", deps, "a")
				test.expect(fs.exists(root .. "/doing/a.txt")):toBe(true)
				Queue.run(policy, "mode", repo, repo .. "/trees", deps, "hands")
				test.expect(printed[#printed]):toBe("hands")
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(#starts):toBe(0)
				Queue.run(policy, "mode", repo, repo .. "/trees", deps, "delegated")
				test.expect(fs.exists(root .. "/doing/a.txt")):toBe(true)
				test.expect(pcall(Queue.run, policy, "claim", repo, repo .. "/trees", deps, "c", nil)):toBe(false)
				test.expect(fs.exists(root .. "/queue/c.txt")):toBe(true)
				fs.move(root .. "/doing/a.txt", root .. "/queue/a.txt")
				fs.writeStringToFile(root .. "/queue/e.txt", "editor: no\ncap: 1h\nmodel: heavy\nWork.\n")
				policy.helperSlots = function()
					return 2
				end
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(starts):toEqual({ "c", "b" })
				test.expect(table.concat(printed, "\n")):toContain("HELD a: first held by c")
				test.expect(table.concat(printed, "\n")):toContain("HELD e: total helper cap (2)")
				test.expect(table.concat(printed, "\n")):toContain("INVALID d.txt: use one rank")
				test.expect(table.concat(printed, "\n")):toContain("INVALID g.txt: unknown shard nope")
				local light: { [string]: string } = { e = "", f = "rank: 1\n" }
				for name, rank in light do
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: no\ncap: 1h\nmodel: heavy\n" .. rank .. "Work.\n"
					)
				end
				policy.lightSlots = function()
					return 1
				end
				policy.helperSlots = nil
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(starts):toEqual({ "c", "b", "f" })
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(starts):toEqual({ "c", "b", "f" })
				policy.lightSlots = nil
				policy.helperSlots = function()
					return 2
				end
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(starts):toEqual({ "c", "b", "f" })
				test.expect(table.concat(printed, "\n")):toContain("HELD e: total helper cap (2)")
				policy.helperSlots = function()
					return 4
				end
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(starts):toEqual({ "c", "b", "f", "e" })
				fs.writeStringToFile(root .. "/reports/b.txt", "ready")
				local live = true
				local now = 100
				deps.now = function()
					return now
				end
				deps.identity = function(pid)
					return if pid == 3 and not live then nil else "live"
				end
				deps.cpuTime = function()
					return "0:01"
				end
				deps.signal = function(pid, signal)
					assert(pid == 3 and signal == "TERM")
					live = false
					return true
				end
				policy.reportedIdleSeconds = 300
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				now += 299
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(live):toBe(true)
				now += 1
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(live):toBe(false)
				deps.hygiene = function(_, active)
					test.expect(active("b")):toBe(true)
				end
				fs.removeDirectory(repo .. "/trees/b")
				Queue.run(policy, "tick", repo, repo .. "/trees", deps)
				test.expect(table.concat(printed, "\n")):toContain("HELD b: queued brief has a report but no worktree")
				test.expect(table.concat(printed, "\n")):toContain("HELD b: brief remains in queue")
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

		test.it(
			"launches only the secondary, holds its exhausted lanes for the native primary and resumes them after reset",
			function()
				Temporary.run(Temporary.root(), "lane-operation", function(repo)
					local root = repo .. "/ops"
					local trees = repo .. "/trees"
					fs.createDirectory(root .. "/queue", { makeParents = true })
					local live: { [number]: string } = {}
					local now, pid = 1000, 10
					local starts: { string } = {}
					local printed: { string } = {}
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
						primary = {
							engine = "native",
							models = { heavy = "native-model", medium = "mid", light = "native-light" },
							native = true,
						},
						secondary = {
							engine = "extra",
							models = { heavy = "extra-model", medium = "mid", light = "extra-light" },
							reportOnStdout = false,
							args = function(_, _, model: string)
								return { "--model", model }
							end,
							exhaustedUntil = quota({ "limit reached" }, {}, 60),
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
							"editor: " .. heavy .. "\ncap: 10m\nmodel: heavy\nWork.\n"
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
					fs.writeStringToFile(root .. "/queue/d.txt", "editor: no\ncap: 10m\nmodel: light\nWork.\n")
					tick()
					test.expect(#starts):toBe(2)
					test.expect(fs.readFileToString(root .. "/extra-exhausted-until")):toBe("1040\n")
					test.expect(printed[#printed]):toBe(
						"WAITING for native native (extra exhausted until "
							.. os.date("%Y-%m-%d %H:%M", 1040)
							.. "): a (native-model, in place), d (native-light)"
					)
					printed = {}
					Queue.run(policy, "status", repo, trees, deps)
					test.expect(table.concat(printed, "\n"))
						:toContain("WAITING for native native (extra exhausted until")
					now = 1041
					tick()
					test.expect(starts):toEqual({ "a/extra-model", "c/extra-model", "a/extra-model", "d/extra-light" })
					test.expect(fs.readFileToString(root .. "/reports/a.resume")):toContain("original lane cap")
					fs.writeStringToFile(root .. "/extra-exhausted-until", "99999\n")
					live[14] = nil
					fs.writeStringToFile(root .. "/reports/d.txt", "Done.\n")
					now += 10
					tick()
					test.expect(fs.readFileToString(root .. "/extra-exhausted-until")):toBe("0\n")
					deps.executable = function()
						return nil
					end
					brief("f", "no")
					tick()
					test.expect(printed[#printed])
						:toBe("WAITING for native native (extra is not installed): f (native-model)")
					deps.secondary = nil
					tick()
					test.expect(printed[#printed])
						:toBe("WAITING for native native (no secondary harness): f (native-model)")
					test.expect(#starts):toBe(4)
					test.expect(fs.readFileToString(root .. "/runs.tsv")).never:toContain("\tnative")
					local action, target, note = Queue.action({ "lanes", "continue", "d", "Retry the blocked step." })
					local function request()
						Queue.run(policy, action, repo, trees, deps, target, note)
					end
					live[14] = "14"
					deps.helpers = function(_: string): { [string]: boolean }
						return { d = false }
					end
					test.expect(pcall(request)):toBe(false)
					deps.helpers = function(_: string): { [string]: boolean }
						return {}
					end
					fs.removeDirectory(trees .. "/d")
					test.expect(pcall(request)):toBe(false)
					fs.createDirectory(trees .. "/d")
					fs.createDirectory(root .. "/land-queue")
					fs.writeStringToFile(root .. "/land-queue/results", "1-d\tLANDED d abc123\n")
					test.expect(pcall(request)):toBe(false)
					fs.remove(root .. "/land-queue/results")
					now += 3600
					request()
					test.expect(pcall(request)):toBe(false)
					test.expect(fs.readFileToString(root .. "/reports/d.1.txt")):toBe("Done.\n")
					tick()
					test.expect(printed[#printed]):toContain("d (native-light, in place)")
					now += 3600
					deps.secondary = {
						engine = "extra",
						models = { heavy = "h", medium = "mid", light = "s" },
						reportOnStdout = false,
						args = function(_, _, model: string)
							return { model }
						end,
						exhaustedUntil = function()
							return nil
						end,
					}
					deps.executable = function(name)
						return name
					end
					tick()
					test.expect(starts[5]):toBe("d/s")
					local input = fs.readFileToString(root .. "/reports/d.resume")
					test.expect(input):toContain("Retry the blocked step.")
					test.expect(input):toContain(os.date("!%Y-%m-%d %H:%M:%S UTC", now + 600))
					return true
				end)
			end
		)

		test.it("relaunches a lane that dies at startup once, then leaves it for review", function()
			Temporary.run(Temporary.root(), "lane-startup", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				fs.createDirectory(root .. "/reports", { makeParents = true })
				local live: { [number]: string } = {}
				local now, pid = os.time(), 10
				local starts: { string } = {}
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
					primary = {
						engine = "native",
						models = { heavy = "native-model", medium = "mid", light = "native-light" },
						native = true,
					},
					secondary = {
						engine = "extra",
						models = { heavy = "extra-model", medium = "mid", light = "extra-light" },
						reportOnStdout = false,
						args = function(_, _, model: string)
							return { "--model", model }
						end,
						exhaustedUntil = quota({ "limit reached" }, {}, 60),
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
				fs.writeStringToFile(root .. "/queue/a.txt", "editor: no\ncap: 10m\nmodel: heavy\nWork.\n")
				tick()
				test.expect(starts):toEqual({ "a" })
				live[11] = nil
				fs.writeStringToFile(root .. "/reports/a.log", "error: unknown flag\n")
				now += 5
				tick()
				test.expect(starts):toEqual({ "a", "a" })
				live[12] = nil
				fs.writeStringToFile(root .. "/reports/a.log", "error: unknown flag\n")
				now += 5
				tick()
				tick()
				test.expect(starts):toEqual({ "a", "a" })
				now += 150
				fs.remove(root .. "/reports/a.log")
				deps.bootTime = function()
					return now - 1
				end
				tick()
				test.expect(starts):toEqual({ "a", "a", "a" })
				tick()
				test.expect(starts):toEqual({ "a", "a", "a" })
				return true
			end)
		end)

		test.it("falls through to the next secondary harness when the first is exhausted or missing", function()
			Temporary.run(Temporary.root(), "lane-fallthrough", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				fs.createDirectory(root .. "/reports", { makeParents = true })
				local live: { [number]: string } = {}
				local now, pid = os.time(), 10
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
					primary = {
						engine = "native",
						models = { heavy = "native-model", medium = "mid", light = "native-light" },
						native = true,
					},
					secondaries = { harness("first"), harness("second") },
					executable = function(name)
						return if installed[name] then name else nil
					end,
					print = function(line)
						table.insert(printed, line)
					end,
					run = function(argv, _cwd)
						if argv[1] == "git" then
							fs.createDirectory(argv[#argv - 1], { makeParents = true })
							return ""
						end
						table.insert(launched, argv[8])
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
				fs.writeStringToFile(root .. "/queue/a.txt", "editor: no\ncap: 30m\nmodel: heavy\nWork.\n")
				tick()
				test.expect(launched):toEqual({ "first" })
				live[11] = nil
				fs.writeStringToFile(root .. "/reports/a.log", "error: limit reached\n")
				now += 30
				tick()
				test.expect(launched):toEqual({ "first", "second" })
				test.expect(assert(tonumber(fs.readFileToString(root .. "/first-exhausted-until"))) > now):toBe(true)
				test.expect(fs.exists(root .. "/second-exhausted-until")):toBe(false)
				installed.second = false
				fs.writeStringToFile(root .. "/queue/b.txt", "editor: no\ncap: 30m\nmodel: heavy\nWork.\n")
				Queue.run(policy, "status", repo, trees, deps)
				local waiting = ""
				for _, line in printed do
					if string.find(line, "WAITING", 1, true) then
						waiting = line
					end
				end
				test.expect(waiting):toContain("first exhausted until")
				test.expect(waiting):toContain("second is not installed")
				deps.secondaries = { harness("first"), harness("first") }
				test.expect(pcall(tick)):toBe(false)
				deps.secondaries = { harness("second") }
				deps.secondary = harness("first")
				test.expect(pcall(tick)):toBe(false)
				return true
			end)
		end)

		test.it("keeps objective lanes going on the secondary", function()
			Temporary.run(Temporary.root(), "lane-objectives", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				fs.writeStringToFile(repo .. "/BACKLOG.md", '<a name="speed"></a>\n')
				local live: { [number]: string } = {}
				local pid = 10
				local starts: { string } = {}
				local printed: { string } = {}
				local inputs: { string } = {}
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return 1000
					end,
					hygiene = function() end,
					identity = function(id)
						return live[id]
					end,
					helpers = function()
						return {}
					end,
					primary = {
						engine = "native",
						models = { heavy = "m", medium = "mid", light = "s" },
						native = true,
					},
					secondary = {
						engine = "extra",
						models = { heavy = "m", medium = "mid", light = "s" },
						reportOnStdout = true,
						args = function()
							return {}
						end,
						exhaustedUntil = quota({ "usage limit" }, {}, 600),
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
				fs.writeStringToFile(
					root .. "/queue/fast-1.txt",
					"editor: no\ncap: 10m\nmodel: heavy\nobjective: speed\nWork.\n"
				)
				fs.writeStringToFile(
					root .. "/queue/odd.txt",
					"editor: no\ncap: 10m\nmodel: heavy\nobjective: missing\nWork.\n"
				)
				tick()
				test.expect(starts):toEqual({ "fast-1" })
				test.expect(fs.readFileToString(inputs[1])):toContain(root .. "/next/fast-1.txt")
				test.expect(table.concat(printed, "\n")):toContain("INVALID odd.txt")
				fs.createDirectory(root .. "/next")
				fs.writeStringToFile(
					root .. "/next/fast-1.txt",
					"editor: no\ncap: 10m\nmodel: heavy\nobjective: speed\nMore.\n"
				)
				tick()
				test.expect(fs.exists(root .. "/queue/fast-2.txt")):toBeFalsy()
				fs.createDirectory(root .. "/land-queue")
				fs.writeStringToFile(root .. "/land-queue/000000000001-fast-1.txt", "")
				tick()
				test.expect(fs.exists(root .. "/next/fast-1.txt")):toBeFalsy()
				test.expect(starts[2]):toBe("fast-2")
				return true
			end)
		end)

		test.it("passes the brief as the value of a harness's prompt flag", function()
			Temporary.run(Temporary.root(), "lane-prompt-flag", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				local live: { [number]: string } = {}
				local pid = 10
				local launched: { { string } } = {}
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return 1000
					end,
					hygiene = function() end,
					identity = function(id)
						return live[id]
					end,
					helpers = function()
						return {}
					end,
					primary = {
						engine = "native",
						models = { heavy = "m", medium = "mid", light = "s" },
						native = true,
					},
					secondary = {
						engine = "prompted",
						models = { heavy = "m", medium = "mid", light = "s" },
						reportOnStdout = true,
						promptFlag = "--print",
						args = function(_tree, _report, model)
							return { "--model", model }
						end,
						exhaustedUntil = quota({ "usage limit" }, {}, 600),
					},
					executable = function(name)
						return name
					end,
					print = function() end,
					run = function(argv, _cwd)
						if argv[1] == "git" then
							fs.createDirectory(argv[#argv - 1], { makeParents = true })
							return ""
						end
						table.insert(launched, argv)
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
				}
				fs.writeStringToFile(
					root .. "/queue/asked.txt",
					"editor: no\ncap: 10m\nmodel: heavy\nWork the brief.\n"
				)
				Queue.run(policy, "tick", repo, trees, deps)
				test.expect(#launched):toBe(1)
				local argv = launched[1]
				test.expect(argv[#argv - 3]):toBe("--model")
				test.expect(argv[#argv - 2]):toBe("m")
				test.expect(argv[#argv - 1]):toBe("--print")
				test.expect(argv[#argv]):toContain("Work the brief.")
				return true
			end)
		end)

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
						models = { heavy = "m", medium = "mid", light = "s" },
						native = true,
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
				fs.writeStringToFile(root .. "/queue/next.txt", "editor: yes\ncap: 10m\nmodel: heavy\nWork.\n")
				Queue.run(policy, "tick", repo, trees, deps)
				test.expect(signals):toEqual({ "TERM 5", "TERM 6", "KILL 6" })
				test.expect(protected):toEqual({ "recent" })
				test.expect(starts):toEqual({})
				return true
			end)
		end)

		test.it("refuses unchecked briefs, reports stalls and protects live resources from other callers", function()
			Temporary.run(Temporary.root(), "lane-guards", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				for _, path in { root .. "/queue", root .. "/doing", trees .. "/busy", trees .. "/done" } do
					fs.createDirectory(path, { makeParents = true })
				end
				local printed: { string } = {}
				local signals: { string } = {}
				local owners: { [number]: string } = { [4] = "d", [5] = "a", [6] = "b", [7] = "c", [8] = "e" }
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return 5000
					end,
					hygiene = function() end,
					identity = function(id)
						return owners[id]
					end,
					helpers = function(): { [string]: boolean }
						return { helped = true }
					end,
					primary = {
						engine = "native",
						models = { heavy = "m", medium = "mid", light = "s" },
						native = true,
					},
					executable = function()
						return nil
					end,
					print = function(line)
						table.insert(printed, line)
					end,
					run = function()
						error("unexpected command")
					end,
					resources = function()
						return {
							{ pid = 4, age = 60, path = trees .. "/helped/place.file" },
							{ pid = 5, age = 60, path = trees .. "/busy/place.file" },
							{ pid = 6, age = 60, path = trees .. "/done/place.file" },
							{ pid = 7, age = 900 },
							{ pid = 8, age = 60, path = repo .. "/elsewhere/place.file" },
						}
					end,
					signal = function(id, signal)
						table.insert(signals, signal .. " " .. id)
						owners[id] = nil
						return true
					end,
					modified = function(path)
						return if path:find("/old.txt", 1, true) then 1000 else 4900
					end,
					behind = function(_, revision)
						return if revision == "abcdef1" then 3 elseif revision == "abcdef2" then 99 else nil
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
					owners = { roots = {}, orphanAge = 1800, markers = "doing" },
					premise = { behind = 10 },
					stall = { waiting = 3600, resource = 600 },
				}
				local function brief(name: string, premise: string): string
					local file = root .. "/queue/" .. name .. ".txt"
					fs.writeStringToFile(file, "editor: no\ncap: 10m\nmodel: heavy\n" .. premise .. "Work.\n")
					return file
				end
				local old = brief("old", "verified: abcdef1\n")
				local missing = brief("missing", "")
				brief("stale", "verified: abcdef2\n")
				brief("unknown", "verified: fffffff\n")
				brief("fresh", "verified: abcdef1\n")
				fs.writeStringToFile(root .. "/doing/busy.txt", "editor: yes\nverified: abcdef2\n")
				fs.writeStringToFile(root .. "/doing/blind.txt", "editor: yes\n")
				Queue.run(policy, "tick", repo, trees, deps)
				local output = table.concat(printed, "\n")
				test.expect(output):toContain("INVALID missing.txt: name the commit")
				test.expect(output):toContain("INVALID stale.txt: verified commit abcdef2 is 99 commits behind trunk")
				test.expect(output):toContain("INVALID unknown.txt: verified commit fffffff is not on trunk")
				test.expect(output):toContain("INVALID doing/blind.txt: name the commit")
				test.expect(output):toContain("STALLED old waited 4000s")
				test.expect(output):toContain("STALLED editor PID 7 has had no open document for 900s")
				test.expect(output:find("busy.txt", 1, true)):toBeNil()
				test.expect(output:find("STALLED fresh", 1, true)):toBeNil()
				Queue.run(policy, "admit", repo, trees, deps, old)
				local caller = repo
				deps.realpath = function(directory)
					return if directory == "." then caller else directory
				end
				local function refused(action: string, target: string): string
					local ok, problem = pcall(Queue.run, policy, action, repo, trees, deps, target, nil)
					test.expect(ok):toBe(false)
					return tostring(problem)
				end
				test.expect(refused("admit", missing)):toContain("name the commit")
				test.expect(refused("close", "4")):toContain("belongs to helped, which has not finished")
				test.expect(refused("close", "5")):toContain("belongs to busy, which has not finished")
				caller = trees .. "/busy-peer"
				test.expect(refused("close", "5")):toContain("belongs to busy, which has not finished")
				test.expect(refused("close", "7")):toContain("no open document in a lane worktree")
				test.expect(refused("close", "8")):toContain("no open document in a lane worktree")
				test.expect(refused("close", "9")):toContain("is not one of the editor processes")
				test.expect(signals):toEqual({})
				Queue.run(policy, "close", repo, trees, deps, "6")
				test.expect(signals):toEqual({ "TERM 6" })
				caller = trees .. "/busy/nested"
				Queue.run(policy, "close", repo, trees, deps, "5")
				test.expect(signals):toEqual({ "TERM 6", "TERM 5" })
				deps.withExternalClose = function(resource: Queue.ResourceProcess, close: () -> string?): string?
					return if resource.pid == 7 then close() else "reserved"
				end
				test.expect(refused("close", "8")):toContain("reserved")
				Queue.run(policy, "close", repo, trees, deps, "7")
				test.expect(signals):toEqual({ "TERM 6", "TERM 5", "TERM 7" })
				policy.premise = nil
				Queue.run(policy, "admit", repo, trees, deps, missing)
				return true
			end)
		end)

		test.it("holds or resumes a queued brief whose worktree already exists without stopping the tick", function()
			Temporary.run(Temporary.root(), "lane-retained", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				for _, path in
					{ root .. "/queue", root .. "/reports", trees .. "/kept", trees .. "/stale", trees .. "/done" }
				do
					fs.createDirectory(path, { makeParents = true })
				end
				for _, name in { "fresh", "kept", "stale", "done", "gone" } do
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: no\ncap: 10m\nmodel: heavy\nWork.\n"
					)
				end
				fs.writeStringToFile(root .. "/reports/done.txt", "Done.\n")
				fs.writeStringToFile(root .. "/reports/gone.txt", "Done.\n")
				local live: { [number]: string } = {}
				local pid = 10
				local starts: { string } = {}
				local inputs: { [string]: string } = {}
				local printed: { string } = {}
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return 1000
					end,
					hygiene = function() end,
					identity = function(id)
						return live[id]
					end,
					helpers = function()
						return {}
					end,
					primary = {
						engine = "native",
						models = { heavy = "m", medium = "mid", light = "s" },
						native = true,
					},
					secondary = {
						engine = "extra",
						models = { heavy = "m", medium = "mid", light = "s" },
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
						local name = assert(cwd:match("([^/]+)$"))
						table.insert(starts, name)
						inputs[name] = argv[5]
						pid += 1
						live[pid] = tostring(pid)
						return tostring(pid)
					end,
					ahead = function(_, branch, trunk)
						assert(trunk == "trunk")
						return if branch == "work/kept" then 2 else 0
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
				local ok, problem = pcall(Queue.run, policy, "tick", repo, trees, deps, nil, nil)
				test.expect(problem):toBeNil()
				test.expect(ok):toBe(true)
				test.expect(starts):toEqual({ "kept", "fresh" })
				local input = fs.readFileToString(inputs.kept)
				test.expect(input):toContain("Continue from the commits")
				test.expect(input):toContain(os.date("!%Y-%m-%d %H:%M:%S UTC", 1600))
				local output = table.concat(printed, "\n")
				test.expect(output):toContain("HELD stale: worktree already exists with no lane commits")
				test.expect(output):toContain("HELD done: queued brief already has a report")
				test.expect(output):toContain("HELD gone: queued brief already has a report")
				Queue.run(policy, "tick", repo, trees, deps)
				test.expect(starts):toEqual({ "kept", "fresh" })
				printed = {}
				Queue.run(policy, "status", repo, trees, deps)
				test.expect(table.concat(printed, "\n")):toContain("stale\theld\t")
				return true
			end)
		end)

		test.it(
			"resumes a claimed lane without a report after a host restart in place with its original cap",
			function()
				Temporary.run(Temporary.root(), "lane-restart", function(repo)
					local root = repo .. "/ops"
					local trees = repo .. "/trees"
					for _, path in
						{
							root .. "/queue",
							root .. "/doing",
							root .. "/reports",
							trees .. "/dead",
							trees .. "/reported",
							trees .. "/watched",
						}
					do
						fs.createDirectory(path, { makeParents = true })
					end
					local function before(file: string)
						assert(process.run({ "touch", "-t", "202001010000", file }).ok)
					end
					local function claimed(name: string, header: string)
						local file = root .. "/doing/" .. name .. ".txt"
						fs.writeStringToFile(file, "editor: no\ncap: 20m\n" .. header .. "Work.\n")
						before(file)
					end
					claimed("dead", "model: light\n")
					claimed("reported", "model: heavy\n")
					claimed("watched", "model: heavy\n")
					claimed("unplaced", "model: heavy\n")
					fs.writeStringToFile(root .. "/reports/reported.txt", "Done.\n")
					fs.writeStringToFile(root .. "/queue/late.txt", "editor: no\ncap: 20m\nmodel: heavy\nWork.\n")
					before(root .. "/queue/late.txt")
					local now = 1700000000
					local live: { [number]: string } = {}
					local pid = 10
					local starts: { string } = {}
					local printed: { string } = {}
					local deps: Queue.Deps = {
						bootTime = function()
							return 1600000000
						end,
						modified = function(path)
							local ok, metadata = pcall(fs.metadata, path)
							return if ok then math.floor(metadata.modified:toSeconds()) else nil
						end,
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
						helpers = function(): { [string]: boolean }
							return { watched = false }
						end,
						primary = {
							engine = "native",
							models = { heavy = "m", medium = "mid", light = "s" },
							native = true,
						},
						secondary = {
							engine = "extra",
							models = { heavy = "h", medium = "mid", light = "s" },
							reportOnStdout = false,
							args = function(_, _, model: string)
								return { model }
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
							return 2
						end,
						caps = { minimum = 60, maximum = 3600 },
						main = "trunk",
						branchPrefix = "work/",
						owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true },
					}
					Queue.run(policy, "claim", repo, trees, deps, "late")
					Queue.run(policy, "tick", repo, trees, deps)
					test.expect(starts):toEqual({ "dead/s" })
					test.expect(table.concat(printed, "\n")):toContain("RESUMING dead")
					test.expect(fs.exists(root .. "/doing/dead.txt")):toBe(false)
					for _, name in { "reported", "watched", "unplaced", "late" } do
						test.expect(fs.exists(root .. "/doing/" .. name .. ".txt")):toBe(true)
					end
					local input = fs.readFileToString(root .. "/reports/dead.resume")
					test.expect(input):toContain("Continue from the commits")
					test.expect(input):toContain(os.date("!%Y-%m-%d %H:%M:%S UTC", now + 1200))
					now += 60
					Queue.run(policy, "tick", repo, trees, deps)
					test.expect(starts):toEqual({ "dead/s" })
					return true
				end)
			end
		)

		test.it("picks a tier's effort and leaves it unset when the harness names none", function()
			test.expect(Queue.effort({ heavy = "xhigh", light = "low" }, "heavy")):toBe("xhigh")
			test.expect(Queue.effort({ heavy = "xhigh", light = "low" }, "light")):toBe("low")
			test.expect(Queue.effort({ heavy = "xhigh" }, "medium")):toBe(nil)
			test.expect(Queue.effort(nil, "heavy")):toBe(nil)
			test.expect(Queue.effort({ heavy = "xhigh" }, "heavy", "low")):toBe("low")
			test.expect(Queue.effort(nil, "light", "high")):toBe("high")
		end)
		test.it("requires a model tier and prints the native helper prompt from the brief alone", function()
			Temporary.run(Temporary.root(), "lane-prompt", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				for _, path in { root .. "/queue", root .. "/doing" } do
					fs.createDirectory(path, { makeParents = true })
				end
				local printed: { string } = {}
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return 5000
					end,
					hygiene = function() end,
					identity = function()
						return nil
					end,
					helpers = function(): { [string]: boolean }
						return {}
					end,
					primary = {
						engine = "native",
						models = { heavy = "h", medium = "mid", light = "s" },
						efforts = { medium = "high" },
						native = true,
					},
					executable = function()
						return nil
					end,
					print = function(line)
						table.insert(printed, line)
					end,
					run = function()
						error("unexpected command")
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
					owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true },
					prompt = { skill = "lane", never = "push to trunk.", headers = { "Shards" } },
				}
				local function refusal(action: string, file: string): string
					local ok, problem = pcall(Queue.run, policy, action, repo, trees, deps, file, nil)
					test.expect(ok):toBe(false)
					return tostring(problem)
				end
				fs.writeStringToFile(root .. "/queue/bare.txt", "editor: no\ncap: 10m\nWork.\n")
				test.expect(refusal("admit", root .. "/queue/bare.txt"))
					:toContain("use one model: heavy, model: medium")
				fs.writeStringToFile(root .. "/queue/odd.txt", "editor: no\ncap: 10m\nmodel: huge\nWork.\n")
				test.expect(refusal("admit", root .. "/queue/odd.txt")):toContain("use one model")
				fs.writeStringToFile(
					root .. "/doing/job.txt",
					"editor: no\ncap: 10m\nmodel: medium\nShards: home\nWork.\n"
				)
				Queue.run(policy, "prompt", repo, trees, deps, "job")
				local lines = printed[1]:split("\n")
				test.expect(lines[1]):toBe("model: mid, effort: high")
				test.expect(printed[1]):toContain("Load and follow the `lane` skill.")
				test.expect(printed[1]):toContain("Brief: " .. root .. "/doing/job.txt (read all of it; cap 10m).")
				test.expect(printed[1]):toContain("Work only in " .. trees .. "/job on branch work/job.")
				test.expect(printed[1]):toContain("Headless: use no editor.")
				fs.writeStringToFile(
					root .. "/doing/deep.txt",
					"editor: no\ncap: 10m\nmodel: medium\neffort: xhigh\nShards: home\nWork.\n"
				)
				Queue.run(policy, "prompt", repo, trees, deps, "deep")
				test.expect(printed[#printed]:split("\n")[1]):toBe("model: mid, effort: xhigh")
				fs.writeStringToFile(
					root .. "/queue/twice.txt",
					"editor: no\ncap: 10m\nmodel: light\neffort: low\neffort: high\nWork.\n"
				)
				test.expect(refusal("admit", root .. "/queue/twice.txt")):toContain("use one effort")
				test.expect(printed[1]):toContain("Shards: home")
				test.expect(printed[1]):toContain("Never: push to trunk.")
				test.expect(printed[1]):toContain("Write the report to " .. root .. "/reports/job.txt")
				test.expect(printed[1])
					:toContain("a Verdict: line holding exactly one of the words ready, blocked or finding")
				test.expect(refusal("prompt", "unclaimed")):toContain("is not claimed")
				return true
			end)
		end)

		test.it(
			"claims a lane under the lock, runs its setup after releasing it and lands while a claim holds it",
			function()
				Temporary.run(Temporary.root(), "lane-claim", function(repo)
					local root = repo .. "/ops"
					local trees = repo .. "/trees"
					fs.createDirectory(root .. "/queue", { makeParents = true })
					fs.createDirectory(root .. "/doing", { makeParents = true })
					fs.writeStringToFile(root .. "/queue/job.txt", "editor: no\ncap: 10m\nmodel: medium\nWork.\n")
					local commands: { string } = {}
					local printed: { string } = {}
					local duringSetup: { string } = {}
					local landed: { string } = {}
					local deps: Queue.Deps = {
						land = function(_, entries)
							table.insert(landed, entries[1].name)
							return "LANDED " .. entries[1].name .. " abc123"
						end,
						now = function()
							return 5000
						end,
						hygiene = function() end,
						identity = function()
							return nil
						end,
						helpers = function(): { [string]: boolean }
							return {}
						end,
						primary = {
							engine = "native",
							models = { heavy = "h", medium = "mid", light = "s" },
							native = true,
						},
						executable = function()
							return nil
						end,
						print = function(line)
							table.insert(printed, line)
						end,
						run = function(argv: { string }, cwd: string): string
							table.insert(commands, table.concat(argv, " ") .. " @ " .. cwd)
							if argv[1] == "git" then
								fs.createDirectory(argv[#argv - 1], { makeParents = true })
							else
								local name = assert(cwd:match("([^/]+)$"))
								table.insert(
									duringSetup,
									("lock=%s marker=%s printed=%d"):format(
										tostring(fs.exists(root .. "/tick.lock")),
										tostring(fs.exists(root .. "/doing/" .. name .. ".txt")),
										#printed
									)
								)
								assert(name ~= "broken", "setup exited 1")
							end
							return ""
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
						owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true },
						worktreeCommand = function(argv: { string }): { string }
							return { argv[1], "-c", "lfs.fetchexclude=helper-notes/**", table.unpack(argv, 2) }
						end,
						setup = { "lute", "lute/tools/worker-setup.luau" },
						prompt = {
							skill = "lane",
							never = "push to trunk.",
							neverAddition = "Run no non-Luau scripts.",
						},
					}
					Queue.run(policy, "claim", repo, trees, deps, "job")
					test.expect(commands[1]):toBe(
						"git -c lfs.fetchexclude=helper-notes/** worktree add -b work/job -- "
							.. trees
							.. "/job trunk @ "
							.. repo
					)
					test.expect(commands[2]):toBe("lute lute/tools/worker-setup.luau @ " .. trees .. "/job")
					test.expect(duringSetup[1]):toBe("lock=false marker=true printed=0")
					test.expect(printed[#printed]):toBe("CLAIMED job")
					test.expect(fs.exists(root .. "/doing/job.txt")):toBe(true)
					test.expect(fs.exists(root .. "/queue/job.txt")):toBe(false)
					fs.writeStringToFile(root .. "/queue/broken.txt", "editor: no\ncap: 10m\nmodel: medium\nWork.\n")
					local set, failure = pcall(Queue.run, policy, "claim", repo, trees, deps, "broken", nil)
					test.expect(set):toBe(false)
					test.expect(tostring(failure))
						:toContain("claimed broken, but setup failed in " .. trees .. "/broken")
					test.expect(tostring(failure)):toContain("rerun lute lute/tools/worker-setup.luau there")
					test.expect(fs.exists(root .. "/doing/broken.txt")):toBe(true)
					test.expect(fs.exists(root .. "/tick.lock")):toBe(false)
					LandQueue.enqueue(root .. "/land-queue", "ready")
					fs.createDirectory(root .. "/tick.lock")
					local ticked, busy = pcall(Queue.run, policy, "tick", repo, trees, deps, nil, nil)
					test.expect(ticked):toBe(false)
					test.expect(tostring(busy)):toContain("so this tick only started queued landings")
					test.expect(landed):toEqual({ "ready" })
					test.expect(printed[#printed]):toContain("LANDED ready abc123")
					fs.removeDirectory(root .. "/tick.lock")
					fs.writeStringToFile(root .. "/queue/again.txt", "editor: no\ncap: 10m\nmodel: medium\nWork.\n")
					fs.createDirectory(trees .. "/again", { makeParents = true })
					local ok, problem = pcall(Queue.run, policy, "claim", repo, trees, deps, "again", nil)
					test.expect(ok):toBe(false)
					test.expect(tostring(problem)):toContain("native claim unavailable: again")
					test.expect(fs.exists(root .. "/queue/again.txt")):toBe(true)
					Queue.run(policy, "prompt", repo, trees, deps, "job")
					test.expect(printed[#printed]):toContain("Never: push to trunk. Run no non-Luau scripts.")
					test.expect(printed[#printed]):toContain("exactly one each of the Commits:")
					return true
				end)
			end
		)

		test.it(
			"refuses a claim while more landings wait than the limit and relanes a lane onto a fresh brief",
			function()
				Temporary.run(Temporary.root(), "lane-relane", function(repo)
					local root = repo .. "/ops"
					local trees = repo .. "/trees"
					local function git(cwd: string, ...: string): string
						local result = process.run({ "git", ... }, { cwd = cwd })
						assert(result.ok, result.stderr)
						return (result.stdout:gsub("%s+$", ""))
					end
					git(repo, "init", "-q", "-b", "trunk")
					git(repo, "config", "user.name", "Fixture")
					git(repo, "config", "user.email", "fixture@example.invalid")
					git(repo, "commit", "-q", "--allow-empty", "-m", "base")
					local trunk = git(repo, "rev-parse", "HEAD")
					git(repo, "worktree", "add", "-q", "-b", "work/12-job", trees .. "/12-job", "trunk")
					git(trees .. "/12-job", "commit", "-q", "--allow-empty", "-m", "first step")
					git(trees .. "/12-job", "commit", "-q", "--allow-empty", "-m", "second step")
					local first = git(repo, "rev-parse", "work/12-job~1")
					local second = git(repo, "rev-parse", "work/12-job")
					for _, directory in { "queue", "doing", "landing" } do
						fs.createDirectory(root .. "/" .. directory, { makeParents = true })
					end
					local brief = "editor: no\ncap: 10m\nverified: 1234567\nmodel: medium\n\nDo the job.\n"
					fs.writeStringToFile(root .. "/landing/12-job.txt", brief)
					fs.writeStringToFile(root .. "/doing/busy.txt", brief)
					fs.writeStringToFile(root .. "/queue/next.txt", "editor: no\ncap: 10m\nmodel: medium\nWork.\n")
					local land = root .. "/land-queue"
					LandQueue.enqueue(land, "12-job", "publish the job")
					LandQueue.enqueue(land, "other")
					local busy = LandQueue.enqueue(land, "busy")
					fs.move(land .. "/" .. busy, land .. "/" .. busy:gsub("%.txt$", ".running"))
					local printed: { string } = {}
					local deps = Queue.host({
						primary = {
							engine = "native",
							models = { heavy = "default", medium = "mid", light = "small" },
							native = true,
						},
						peers = { helpers = {}, resources = {} },
						executable = function()
							return nil
						end,
						landCommand = { "true" },
					})
					deps.print = function(line: string)
						table.insert(printed, line)
					end
					deps.helpers = function(): { [string]: boolean }
						return {}
					end
					local policy: Queue.Policy = {
						stateDir = "ops",
						resource = "editor",
						slots = function()
							return 1
						end,
						caps = { minimum = 60, maximum = 3600 },
						main = "trunk",
						branchPrefix = "work/",
						owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true },
						maxWaitingLandings = 1,
						relane = { landing = "landing", hold = "hold" },
					}
					local claimed, refusal = pcall(Queue.run, policy, "claim", repo, trees, deps, "next", nil)
					test.expect(claimed):toBe(false)
					test.expect(tostring(refusal)):toContain(
						"the landing queue holds 2 waiting entries, more than 1; let landing absorb them before claiming next"
					)
					test.expect(fs.exists(root .. "/queue/next.txt")):toBe(true)
					local landing, problem = pcall(Queue.run, policy, "relane", repo, trees, deps, "busy", nil)
					test.expect(landing):toBe(false)
					test.expect(tostring(problem)):toContain("busy is landing now")
					test.expect(fs.exists(root .. "/doing/busy.txt")):toBe(true)
					test.expect(fs.exists(root .. "/queue/busyr.txt") or fs.exists(root .. "/queue/busy-r.txt"))
						:toBe(false)
					Queue.run(policy, "relane", repo, trees, deps, "12-job")
					test.expect(printed[#printed])
						:toBe("RELANED 12-job as 12r-job: 2 commits to carry, brief " .. root .. "/queue/12r-job.txt")
					local fresh = fs.readFileToString(root .. "/queue/12r-job.txt")
					test.expect(
						fresh:sub(1, #("editor: no\ncap: 10m\nverified: " .. trunk .. "\nmodel: medium\n\nRelane: "))
					)
						:toBe("editor: no\ncap: 10m\nverified: " .. trunk .. "\nmodel: medium\n\nRelane: ")
					test.expect(fresh):toContain("  - " .. first .. " first step\n  - " .. second .. " second step\n")
					test.expect(fresh):toContain("Rerun the original brief's checks and write your report.")
					test.expect(fresh):toContain("The reviewer enqueues after review.")
					test.expect(fresh)
						:toContain('Keep the release reason in your report for the reviewer: "publish the job".')
					test.expect(fresh).never:toContain("enqueue at once")
					test.expect(fresh):toContain(root .. "/hold/12-job.txt")
					test.expect(fresh).never:toContain("Do the job.")
					test.expect(fs.readFileToString(root .. "/hold/12-job.txt")):toBe(
						brief
							.. "Relaned as 12r-job: worktree and branch deleted unmerged; carry commits "
							.. first
							.. " "
							.. second
							.. "\n"
					)
					test.expect(fs.exists(root .. "/landing/12-job.txt")):toBe(false)
					test.expect(fs.exists(trees .. "/12-job")):toBe(false)
					test.expect(assert(deps.revision)(repo, "refs/heads/work/12-job")):toBeNil()
					test.expect(LandQueue.held(land)["12-job"]):toBeFalsy()
					test.expect(LandQueue.held(land).other):toBeTruthy()
					test.expect(LandQueue.waiting(land)):toBe(1)
					Queue.run(policy, "claim", repo, trees, deps, "next")
					test.expect(printed[#printed]):toBe("CLAIMED next")
					test.expect(Queue.relaneName("12r-job")):toBe("12rr-job")
					test.expect(Queue.relaneName("plain")):toBe("plain-r")
					return true
				end)
			end
		)

		test.it("requeues an interrupted landing's lanes only while their worktrees are clean", function()
			Temporary.run(Temporary.root(), "lane-interrupted", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				local function git(cwd: string, ...: string): string
					local result = process.run({ "git", ... }, { cwd = cwd })
					assert(result.ok, result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				git(repo, "init", "-q", "-b", "trunk")
				git(repo, "config", "user.name", "Fixture")
				git(repo, "config", "user.email", "fixture@example.invalid")
				git(repo, "commit", "-q", "--allow-empty", "-m", "base")
				local land = root .. "/land-queue"
				for _, name in { "clean", "dirty", "rebasing" } do
					local tree = trees .. "/" .. name
					git(repo, "worktree", "add", "-q", "-b", "work/" .. name, tree, "trunk")
					local file = if name == "rebasing" then "shared.txt" else name .. ".txt"
					fs.writeStringToFile(tree .. "/" .. file, name .. "\n")
					git(tree, "add", file)
					git(tree, "commit", "-q", "-m", name)
					local entry = LandQueue.enqueue(land, name):gsub("%.txt$", "")
					fs.writeStringToFile(land .. "/" .. entry .. ".tip", git(tree, "rev-parse", "HEAD"))
					fs.move(land .. "/" .. entry .. ".txt", land .. "/" .. entry .. ".running")
				end
				fs.writeStringToFile(repo .. "/shared.txt", "trunk\n")
				git(repo, "add", "shared.txt")
				git(repo, "commit", "-q", "-m", "trunk moved")
				git(trees .. "/clean", "rebase", "-q", "--onto", "trunk", "trunk~1")
				fs.writeStringToFile(trees .. "/dirty/stray.txt", "left behind\n")
				test.expect(process.run({ "git", "rebase", "-q", "trunk" }, { cwd = trees .. "/rebasing" }).ok)
					:toBe(false)
				local printed: { string } = {}
				local landed: { string } = {}
				local deps = Queue.host({
					primary = {
						engine = "native",
						models = { heavy = "default", medium = "mid", light = "small" },
						native = true,
					},
					peers = { helpers = {}, resources = {} },
					executable = function()
						return nil
					end,
					landCommand = { "true" },
				})
				deps.print = function(line: string)
					table.insert(printed, line)
				end
				deps.land = function(_: string, entries: { LandQueue.Request }): string | number
					for _, entry in entries do
						table.insert(landed, entry.name)
					end
					return "LANDED clean abc123"
				end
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
				fs.createDirectory(root .. "/tick.lock", { makeParents = true })
				local ticked, busy = pcall(Queue.run, policy, "tick", repo, trees, deps, nil, nil)
				test.expect(ticked):toBe(false)
				test.expect(tostring(busy)):toContain("so this tick only started queued landings")
				test.expect(landed):toEqual({ "clean" })
				local log = table.concat(printed, "\n")
				test.expect(log):toContain("REQUEUED clean: its landing process ended with the lane's worktree clean")
				test.expect(log):toContain(
					"FAIL dirty interrupted landing and its worktree has changes. Review before enqueuing again."
				)
				test.expect(log):toContain(
					"FAIL rebasing interrupted landing and its worktree is mid-rebase or off its branch. Review before enqueuing again."
				)
				test.expect(LandQueue.failed(land).clean):toBe(false)
				return true
			end)
		end)

		test.it("accepts a report summary only with a verdict word and exactly one line of each other kind", function()
			local Reports = require("./lib/lane-reports")
			local good = "Verdict: ready\nCommits: a1\nChecks: spec 0\nFrames: none\nUnproven: none\nNext: land\n"
			test.expect(Reports.summaryProblem(good)):toBeNil()
			local wrongVerdict = string.gsub(good, "ready", "great")
			test.expect(Reports.summaryProblem(wrongVerdict)):toContain("ready|blocked|finding")
			local repeated = good .. "Checks: again\n"
			test.expect(Reports.summaryProblem(repeated)):toContain("one Checks: line")
		end)
	end)
end
