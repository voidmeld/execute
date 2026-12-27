--!strict
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local Runner = require("./lib/check-runner")
local Check = require("./lib/checkout-check")
local Queue = require("./lib/land-queue")
local Landing = require("./lib/landing")
local Peers = require("./lib/lane-peers")
local Slots = require("./lib/ops-slots")
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")

local function git(cwd: string, ...: string): string
	local result = process.run({ "git", "-c", "commit.gpgSign=false", ... }, { cwd = cwd })
	assert(result.ok, result.stderr)
	return (result.stdout:gsub("%s+$", ""))
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.it(
		"rejects at enqueue, repeats the batch screen and shares helper, landing and release passes by tree",
		function()
			Temporary.run(Temporary.root(), "enqueue-screen", function(home)
				local repo, tree = home .. "/repo", home .. "/lane"
				git(home, "init", "-q", "--bare", "-b", "main", home .. "/origin")
				git(home, "clone", "-q", home .. "/origin", repo)
				git(repo, "config", "user.name", "Fixture")
				git(repo, "config", "user.email", "fixture@example.invalid")
				git(repo, "commit", "--allow-empty", "-qm", "base")
				git(repo, "push", "-q", "origin", "HEAD:main")
				git(repo, "worktree", "add", "-qb", "work/lane", tree)
				fs.writeStringToFile(tree .. "/story", "edit")
				git(tree, "add", ".")
				git(tree, "commit", "-qm", "story")
				local reviewed = git(tree, "rev-parse", "HEAD")
				local calls: { string } = {}
				local invalid, evidence = true, false
				local log: { string } = {}
				local cache = Runner.host(home .. "/passes", "v1", process.run)
				local policy: Landing.Policy = {
					config = function()
						return {
							repo = repo,
							worktree = tree,
							branch = "work/lane",
							main = "main",
							remote = "origin",
							setup = { "true" },
							check = { "true" },
							release = { "git", "merge", "--ff-only" },
						}
					end,
					lock = function()
						return home .. "/lock"
					end,
					queue = function()
						return home .. "/queue"
					end,
					report = function()
						table.insert(calls, "review")
						assert(evidence, "missing evidence")
						return "Verdict: ready\nCommits: a1\nChecks: spec 0\nFrames: none\nUnproven: none\nNext: land\n"
					end,
					progress = function(line)
						table.insert(log, line)
					end,
					peers = function(): Peers.Source
						return {
							processes = function()
								return {}
							end,
							pause = function()
								return nil
							end,
						}
					end,
					commands = function(): Peers.Commands
						return {
							load = function()
								return { average = 15, cores = 12 }
							end,
							run = function(argv, cwd): Peers.Result
								if argv[2] == "landing,slow" then
									table.insert(calls, argv[2])
									Runner.plan(cache, cwd, { "landing" }).passed({ "landing" })
									return { exitcode = 1, stdout = "Shard slow failed: timed out", stderr = "" }
								end
								if argv[1] == "design" or argv[1] == "analysis" or argv[1] == "group" then
									table.insert(calls, argv[2] or argv[1])
									local bad = argv[1] == "design" and invalid
									return {
										exitcode = if bad then 1 else 0,
										stdout = if bad then "round trip failed" else "",
										stderr = "",
									}
								end
								return process.run(argv, { cwd = cwd })
							end,
							releaseRunning = function()
								return false
							end,
							waitForPoll = function() end,
						}
					end,
					precheck = {
						pool = { directory = home .. "/slots", limit = 1 },
						commands = function(_, _, paths, base)
							assert(base == git(repo, "rev-parse", "origin/main"))
							assert(#paths == 1 and paths[1] == "story")
							return { { "design" }, { "analysis", paths[1] } }
						end,
					},
					cache = cache,
					groups = {
						rules = {},
						named = function()
							return { "helper", "landing", "slow" }
						end,
						command = function(name)
							return { "group", name }
						end,
						commands = function(names)
							return { { "group", table.concat(names, ",") } }
						end,
					},
				}
				local function enqueue(): (boolean, string)
					return Landing.command(policy, home, { "land", "enqueue", "lane" })
				end
				local ok, message = enqueue()
				test.expect(ok):toBe(false)
				test.expect(message):toContain("missing evidence")
				evidence = true
				ok, message = enqueue()
				test.expect(ok):toBe(false)
				local path = assert(message:match("full output in ([^;]+)"))
				test.expect(fs.readFileToString(path)):toContain("round trip failed")
				test.expect(Queue.waiting(home .. "/queue")):toBe(0)
				test.expect(git(tree, "rev-parse", "HEAD")):toBe(reviewed)
				invalid = false
				test.expect((enqueue())):toBe(true)
				test.expect(Queue.waiting(home .. "/queue")):toBe(1)
				test.expect(calls):toEqual({ "review", "review", "design", "review", "design", "story" })
				local function pass(): Runner.Result
					return { exitcode = 0, stdout = "", stderr = "" }
				end
				local options: Runner.Options = { label = "helper", log = function() end, run = pass }
				local _, hit = Runner.check(options, cache, tree, "helper")
				test.expect(hit):toBe(false)
				local hash = git(tree, "rev-parse", "HEAD^{tree}")
				Queue.withdraw(home .. "/queue", "lane")
				table.clear(calls)
				local landed, result = Landing.command(policy, home, { "land", "lane" })
				assert(landed, result)
				test.expect(calls):toEqual({ "review", "design", "story", "landing,slow", "slow" })
				test.expect(table.concat(log, "\n")):toContain("groups reused 1, run 2")
				test.expect(git(repo, "rev-parse", "HEAD^{tree}")):toBe(hash)
				local release = home .. "/release"
				git(repo, "worktree", "add", "--detach", release, "HEAD")
				local count = 0
				local function releaseCheck(name: string)
					local run = Check.start({
						name = name,
						cache = cache,
						owner = 1,
						label = "release",
						passLine = "passed",
						ready = function()
							return { source = reviewed, tree = hash, root = release }
						end,
						busy = function()
							return false
						end,
						spawn = function(work)
							work()
						end,
						checkout = function()
							return "aa"
						end,
						write = function(record)
							if record.state ~= "running" then
								table.insert(calls, record.state)
							end
						end,
						run = function()
							count += 1
							return 0, "passed", "log"
						end,
						wait = function()
							error("no wait")
						end,
						finish = function() end,
						log = function() end,
					})
					run.settle()
				end
				table.clear(calls)
				releaseCheck("helper")
				releaseCheck("landing")
				releaseCheck("slow")
				releaseCheck("extended")
				test.expect(calls):toEqual({ "done", "done", "done", "done" })
				test.expect(count):toBe(1)
				local _, extended = Runner.check(options, cache, repo, "extended")
				test.expect(extended):toBe(true)
				fs.writeStringToFile(repo .. "/dirty", "changed")
				local _, dirty = Runner.check(options, cache, repo, "extended")
				test.expect(dirty):toBe(false)
				fs.remove(repo .. "/dirty")
				fs.writeStringToFile(repo .. "/story", "changed")
				git(repo, "commit", "-am", "another change")
				local _, changed = Runner.check(options, cache, repo, "extended")
				test.expect(changed):toBe(false)
				return true
			end)
		end
	)
	local function exercise(home: string, allFail: boolean, busy: boolean?)
		local repo, origin = home .. "/repo", home .. "/origin.git"
		git(home, "init", "-q", "--bare", "-b", "main", origin)
		git(home, "clone", "-q", origin, repo)
		git(repo, "config", "user.name", "Fixture")
		git(repo, "config", "user.email", "fixture@example.invalid")
		git(repo, "commit", "--allow-empty", "-qm", "base")
		local names = { "a", "b", "c", "d" }
		local original: { [string]: string } = {}
		for _, name in names do
			local tree = home .. "/" .. name
			git(repo, "worktree", "add", "-qb", "work/" .. name, tree)
			fs.writeStringToFile(tree .. "/" .. name, name)
			git(tree, "add", ".")
			git(tree, "commit", "-qm", name)
			original[name] = git(tree, "rev-parse", "HEAD")
		end
		fs.writeStringToFile(repo .. "/trunk", "new")
		git(repo, "add", ".")
		git(repo, "commit", "-qm", "advance trunk")
		git(repo, "push", "-q", "origin", "HEAD:main")
		local base = git(repo, "rev-parse", "HEAD")
		local pool: Slots.Pool = {
			directory = home .. "/slots",
			limit = 2,
			identity = function()
				return "fixture"
			end,
		}
		local checked: { [string]: number } = {}
		local groups: { string } = {}
		local decisions: { string } = {}
		local active, peak = 0, 0
		local host: Peers.Commands = {
			load = function()
				return { average = if busy then 20 else 3, cores = 12 }
			end,
			run = function(argv, cwd)
				if argv[1] == "design-check" then
					local name = argv[2]
					active += 1
					peak = math.max(peak, active)
					local deadline = os.clock() + 10
					while peak < 2 and os.clock() < deadline do
						task.wait(0.02)
					end
					active -= 1
					checked[name] = (checked[name] or 0) + 1
					if busy and (name == "b" or name == "c") then
						if checked[name] == 1 then
							return {
								exitcode = 1,
								timedOut = name == "b",
								stdout = if name == "c"
									then "story.luau(4,2): TypeError: Code is too complex to typecheck"
									else "",
								stderr = "",
							}
						end
						assert(active == 0)
						for i = 1, pool.limit do
							local files = fs.listDirectory(pool.directory .. "/slot-" .. i)
							assert(#files == 1 and files[1].name:find(".retry-", 1, true))
						end
					end
					local bad = allFail or name == "a"
					return {
						exitcode = if bad then 1 else 0,
						stdout = if bad then "invalid design " .. name else "",
						stderr = "",
					}
				end
				if argv[1] == "groups" then
					table.insert(groups, argv[2])
					assert(decisions[1] and decisions[1]:find("^FAIL a:") and active == 0)
					assert(fs.exists(cwd .. "/b") and fs.exists(cwd .. "/c") and fs.exists(cwd .. "/d"))
					assert(not fs.exists(cwd .. "/a"))
					return { exitcode = 0, stdout = "", stderr = "" }
				end
				if argv[1] == "focused-spec" then
					assert(not allFail and argv[2] ~= "a", "ran a command after a failing check")
					return { exitcode = 0, stdout = "", stderr = "" }
				end
				return process.run(argv, { cwd = cwd })
			end,
			releaseRunning = function()
				return false
			end,
			waitForPoll = function() end,
		}
		local policy: Landing.Policy = {
			precheck = {
				pool = pool,
				commands = function(config, name, paths, fetched)
					assert(fetched == base and git(config.worktree, "rev-parse", "HEAD^") == fetched)
					assert(#paths == 1 and paths[1] == name)
					return { { "design-check", name }, { "focused-spec", name } }
				end,
			},
			config = function(_, name)
				return {
					repo = repo,
					worktree = home .. "/" .. name,
					branch = "work/" .. name,
					main = "main",
					remote = "origin",
					setup = { "true" },
					check = { "true" },
					release = { "git", "merge", "--ff-only" },
				}
			end,
			commands = function()
				return host
			end,
			peers = function(): Peers.Source
				return {
					processes = function()
						return {}
					end,
					pause = function()
						return nil
					end,
				}
			end,
			lock = function()
				return home .. "/lock"
			end,
			queue = function()
				return home .. "/queue"
			end,
			groups = {
				rules = {},
				named = function(_, name)
					return { name }
				end,
				command = function()
					error("expected combined groups")
				end,
				commands = function(selected)
					return { { "groups", table.concat(selected, ",") } }
				end,
			},
			progress = function(line)
				if line:match("^FAIL ") or line:match("^LANDED ") then
					table.insert(decisions, line)
				end
			end,
		}
		local ok, message = Landing.command(policy, home, { "land", "a", "", "b", "", "c", "", "d", "", "a", "" })
		test.expect(ok):toBe(false)
		test.expect(checked):toEqual({ a = 1, b = if busy then 2 else 1, c = if busy then 2 else 1, d = 1 })
		test.expect(peak):toBe(2)
		test.expect(#decisions):toBe(4)
		for _, name in names do
			if allFail or name == "a" then
				local log = assert((message:match("FAIL " .. name .. ": full output in ([^;\n]+)")))
				test.expect(fs.readFileToString(log)):toContain("invalid design " .. name)
				test.expect(git(home .. "/" .. name, "rev-parse", "HEAD")):toBe(original[name])
			else
				test.expect(message):toContain("LANDED " .. name)
				test.expect(git(origin, "show", "main:" .. name)):toBe(name)
			end
		end
		test.expect(groups):toEqual(if allFail then {} else { "b,c,d" })
		if allFail then
			test.expect(git(origin, "rev-parse", "main")):toBe(base)
		end
		for i = 1, pool.limit do
			test.expect(#fs.listDirectory(pool.directory .. "/slot-" .. i)):toBe(0)
		end
	end
	test.it("retries only the overloaded timeout and complexity checks with every precheck slot held", function()
		Temporary.run(Temporary.root(), "busy-precheck", function(home)
			exercise(home, false, true)
			return true
		end)
	end)
	test.it("records a failed isolated tip before checking the surviving lanes together", function()
		Temporary.run(Temporary.root(), "mixed-precheck", function(home)
			exercise(home, false)
			return true
		end)
	end)
	test.it("returns every rejected lane to its reviewed commit and skips groups when none pass", function()
		Temporary.run(Temporary.root(), "red-precheck", function(home)
			exercise(home, true)
			return true
		end)
	end)
	test.it("passes the trunk base to precheck.identity so base-relative checks reuse passes across runs", function()
		Temporary.run(Temporary.root(), "precheck-identity-base", function(home)
			local repo, origin = home .. "/repo", home .. "/origin.git"
			git(home, "init", "-q", "--bare", "-b", "main", origin)
			git(home, "clone", "-q", origin, repo)
			git(repo, "config", "user.name", "Fixture")
			git(repo, "config", "user.email", "fixture@example.invalid")
			git(repo, "commit", "--allow-empty", "-qm", "base")
			git(repo, "push", "-q", "origin", "HEAD:main")
			local firstBase = git(repo, "rev-parse", "HEAD")
			local tree = home .. "/lane"
			git(repo, "worktree", "add", "-qb", "work/lane", tree)
			fs.writeStringToFile(tree .. "/item", "v1")
			git(tree, "add", ".")
			git(tree, "commit", "-qm", "change")
			local cache = Runner.host(home .. "/passes", "fixture-runtime", process.run, false)
			local seenBases: { string } = {}
			local runs = 0
			local policy: Landing.Policy = {
				cache = cache,
				precheck = {
					pool = {
						directory = home .. "/slots",
						limit = 1,
						identity = function()
							return "fixture"
						end,
					},
					commands = function()
						return { { "base-check" } }
					end,
					identity = function(argv: { string }, base: string?): string?
						assert(base ~= nil and #base == 40, "expected trunk base")
						table.insert(seenBases, base)
						return argv[1] .. "@" .. base
					end,
				},
				config = function()
					return {
						repo = repo,
						worktree = tree,
						branch = "work/lane",
						main = "main",
						remote = "origin",
						setup = { "true" },
						check = { "true" },
						release = { "git", "merge", "--ff-only" },
					}
				end,
				commands = function(): Peers.Commands
					return {
						run = function(argv: { string }, cwd: string)
							if argv[1] == "base-check" then
								runs += 1
								return { exitcode = 0, stdout = "", stderr = "" }
							end
							return process.run(argv, { cwd = cwd })
						end,
						releaseRunning = function()
							return false
						end,
						waitForPoll = function() end,
					}
				end,
				peers = function(): Peers.Source
					return {
						processes = function()
							return {}
						end,
						pause = function()
							return nil
						end,
					}
				end,
				lock = function()
					return home .. "/lock"
				end,
				queue = function()
					return home .. "/queue"
				end,
			}
			local ok1 = Landing.command(policy, home, { "land", "enqueue", "lane" })
			local ok2 = Landing.command(policy, home, { "land", "enqueue", "lane" })
			test.expect(ok1):toBe(true)
			test.expect(ok2):toBe(true)
			test.expect(runs):toBe(1)
			test.expect(seenBases):toEqual({ firstBase, firstBase })
			return true
		end)
	end)

	test.it("runs consecutive parallel precheck commands concurrently across serial barriers", function()
		Temporary.run(Temporary.root(), "precheck-parallel", function(home)
			local repo, tree = home .. "/repo", home .. "/lane"
			git(home, "init", "-q", "--bare", "-b", "main", home .. "/origin")
			git(home, "clone", "-q", home .. "/origin", repo)
			git(repo, "config", "user.name", "Fixture")
			git(repo, "config", "user.email", "fixture@example.invalid")
			git(repo, "commit", "--allow-empty", "-qm", "base")
			git(repo, "push", "-q", "origin", "HEAD:main")
			git(repo, "worktree", "add", "-qb", "work/lane", tree)
			fs.writeStringToFile(tree .. "/story", "edit")
			git(tree, "add", ".")
			git(tree, "commit", "-qm", "story")
			local events: { string } = {}
			local active, maxActive = 0, 0
			local policy: Landing.Policy = {
				precheck = {
					pool = { directory = home .. "/slots", limit = 1 },
					commands = function()
						return { { "barrier-setup" }, { "read-a" }, { "read-b" }, { "barrier-end" } }
					end,
					parallel = function(argv: { string }): boolean
						return argv[1]:sub(1, 5) == "read-"
					end,
				},
				config = function()
					return {
						repo = repo,
						worktree = tree,
						branch = "work/lane",
						main = "main",
						remote = "origin",
						setup = { "true" },
						check = { "true" },
						release = { "git", "merge", "--ff-only" },
					}
				end,
				commands = function(): Peers.Commands
					return {
						run = function(argv: { string }, cwd: string)
							if argv[1]:sub(1, 8) == "barrier-" or argv[1]:sub(1, 5) == "read-" then
								table.insert(events, "start:" .. argv[1])
								active += 1
								maxActive = math.max(maxActive, active)
								task.wait(0.05)
								active -= 1
								table.insert(events, "end:" .. argv[1])
								return { exitcode = 0, stdout = "", stderr = "" }
							end
							return process.run(argv, { cwd = cwd })
						end,
						releaseRunning = function()
							return false
						end,
						waitForPoll = function() end,
					}
				end,
				peers = function(): Peers.Source
					return {
						processes = function()
							return {}
						end,
						pause = function()
							return nil
						end,
					}
				end,
				lock = function()
					return home .. "/lock"
				end,
				queue = function()
					return home .. "/queue"
				end,
			}
			local ok, message = Landing.command(policy, home, { "land", "enqueue", "lane" })
			assert(ok, message)
			test.expect(maxActive):toBe(2)
			test.expect(events[1]):toBe("start:barrier-setup")
			test.expect(events[2]):toBe("end:barrier-setup")
			test.expect(events[#events - 1]):toBe("start:barrier-end")
			test.expect(events[#events]):toBe("end:barrier-end")
			return true
		end)
	end)
end
