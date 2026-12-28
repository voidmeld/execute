--!strict
local Double = require("./test-double")
local Host = require("./test-host")
local spec = require("./spec")
local Runner = require("./lib/check-runner")
local Check = require("./lib/checkout-check")
local Queue = require("./lib/land-queue")
local Landing = require("./lib/landing")
local Peers = require("./lib/lane-peers")
local Slots = require("./lib/ops-slots")
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")

local git = Host.git(process.run, true)

return spec(function(_, expect, _, inDirectory)
	inDirectory(
		"rejects at enqueue, repeats the batch screen and shares helper, landing and release passes by tree",
		"enqueue-screen",
		function(home)
			local repo, tree = home .. "/repo", home .. "/lane"
			Host.clone(git, home, home .. "/origin", repo)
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
			local policy = Host.landing(home, "lock", repo, home, tree)
			policy.report = function()
				table.insert(calls, "review")
				assert(evidence, "missing evidence")
				return "Verdict: ready\nCommits: a1\nChecks: spec 0\nFrames: none\nUnproven: none\nNext: land\n"
			end
			policy.progress = function(line: string)
				table.insert(log, line)
			end
			policy.peers = Host.quiet
			policy.commands = function(): Peers.Commands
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
					releaseRunning = Double.returns(false),
					waitForPoll = function() end,
				}
			end
			local precheckConfig: index<Landing.Policy, "precheck"> = {
				pool = { directory = home .. "/slots", limit = 1 },
				commands = function(_, _, paths, base)
					assert(base == git(repo, "rev-parse", "origin/main"))
					assert(#paths == 1 and paths[1] == "story")
					return { { "design" }, { "analysis", paths[1] } }
				end,
			}
			policy.precheck = precheckConfig
			policy.cache = cache
			local groupsConfig: index<Landing.Policy, "groups"> = {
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
			}
			policy.groups = groupsConfig
			local function enqueue(): (boolean, string)
				return Landing.command(policy, home, { "land", "enqueue", "lane" })
			end
			local ok, message = enqueue()
			expect(ok):toBe(false)
			expect(message):toContain("missing evidence")
			evidence = true
			ok, message = enqueue()
			expect(ok):toBe(false)
			local path = assert(message:match("full output in ([^;]+)"))
			expect(fs.readFileToString(path)):toContain("round trip failed")
			expect(Queue.waiting(home .. "/queue")):toBe(0)
			expect(git(tree, "rev-parse", "HEAD")):toBe(reviewed)
			invalid = false
			expect((enqueue())):toBe(true)
			expect(Queue.waiting(home .. "/queue")):toBe(1)
			expect(calls):toEqual({ "review", "review", "design", "review", "design", "story" })
			local function pass(): Runner.Result
				return { exitcode = 0, stdout = "", stderr = "" }
			end
			local options: Runner.Options = { label = "helper", log = function() end, run = pass }
			local _, hit = Runner.check(options, cache, tree, "helper")
			expect(hit):toBe(false)
			local hash = git(tree, "rev-parse", "HEAD^{tree}")
			Queue.withdraw(home .. "/queue", "lane")
			table.clear(calls)
			local landed, result = Landing.command(policy, home, { "land", "lane" })
			assert(landed, result)
			expect(calls):toEqual({ "review", "design", "story", "landing,slow", "slow" })
			expect(table.concat(log, "\n")):toContain("groups reused 1, run 2")
			expect(git(repo, "rev-parse", "HEAD^{tree}")):toBe(hash)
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
					busy = Double.returns(false),
					spawn = function(work)
						work()
					end,
					checkout = Double.returns("aa"),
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
			expect(calls):toEqual({ "done", "done", "done", "done" })
			expect(count):toBe(1)
			local _, extended = Runner.check(options, cache, repo, "extended")
			expect(extended):toBe(true)
			fs.writeStringToFile(repo .. "/dirty", "changed")
			local _, dirty = Runner.check(options, cache, repo, "extended")
			expect(dirty):toBe(false)
			fs.remove(repo .. "/dirty")
			fs.writeStringToFile(repo .. "/story", "changed")
			git(repo, "commit", "-am", "another change")
			local _, changed = Runner.check(options, cache, repo, "extended")
			expect(changed):toBe(false)
		end
	)
	local function exercise(home: string, allFail: boolean, busy: boolean?)
		local repo, origin = home .. "/repo", home .. "/origin.git"
		Host.clone(git, home, origin, repo)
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
			identity = Double.returns("fixture"),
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
			releaseRunning = Double.returns(false),
			waitForPoll = function() end,
		}
		local policy = Host.landing(home, "lock", repo, home)
		local precheckConfig: index<Landing.Policy, "precheck"> = {
			pool = pool,
			commands = function(config, name, paths, fetched)
				assert(fetched == base and git(config.worktree, "rev-parse", "HEAD^") == fetched)
				assert(#paths == 1 and paths[1] == name)
				return { { "design-check", name }, { "focused-spec", name } }
			end,
		}
		policy.precheck = precheckConfig
		policy.commands = function()
			return host
		end
		policy.peers = Host.quiet
		local groupsConfig: index<Landing.Policy, "groups"> = {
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
		}
		policy.groups = groupsConfig
		policy.progress = function(line: string)
			if line:match("^FAIL ") or line:match("^LANDED ") then
				table.insert(decisions, line)
			end
		end
		local ok, message = Landing.command(policy, home, { "land", "a", "", "b", "", "c", "", "d", "", "a", "" })
		expect(ok):toBe(false)
		expect(checked):toEqual({ a = 1, b = if busy then 2 else 1, c = if busy then 2 else 1, d = 1 })
		expect(peak):toBe(2)
		expect(#decisions):toBe(4)
		for _, name in names do
			if allFail or name == "a" then
				local log = assert((message:match("FAIL " .. name .. ": full output in ([^;\n]+)")))
				expect(fs.readFileToString(log)):toContain("invalid design " .. name)
				expect(git(home .. "/" .. name, "rev-parse", "HEAD")):toBe(original[name])
			else
				expect(message):toContain("LANDED " .. name)
				expect(git(origin, "show", "main:" .. name)):toBe(name)
			end
		end
		expect(groups):toEqual(if allFail then {} else { "b,c,d" })
		if allFail then
			expect(git(origin, "rev-parse", "main")):toBe(base)
		end
		for i = 1, pool.limit do
			expect(#fs.listDirectory(pool.directory .. "/slot-" .. i)):toBe(0)
		end
	end
	inDirectory(
		"retries only the overloaded timeout and complexity checks with every precheck slot held",
		"busy-precheck",
		function(home)
			exercise(home, false, true)
		end
	)
	inDirectory(
		"records a failed isolated tip before checking the surviving lanes together",
		"mixed-precheck",
		function(home)
			exercise(home, false)
		end
	)
	inDirectory(
		"returns every rejected lane to its reviewed commit and skips groups when none pass",
		"red-precheck",
		function(home)
			exercise(home, true)
		end
	)
	inDirectory(
		"passes the trunk base to precheck.identity so base-relative checks reuse passes across runs",
		"precheck-identity-base",
		function(home)
			local repo, origin = home .. "/repo", home .. "/origin.git"
			Host.clone(git, home, origin, repo)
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
			local policy = Host.landing(home, "lock", repo, home, tree)
			policy.cache = cache
			local precheckConfig: index<Landing.Policy, "precheck"> = {
				pool = {
					directory = home .. "/slots",
					limit = 1,
					identity = Double.returns("fixture"),
				},
				commands = function()
					return { { "base-check" } }
				end,
				identity = function(argv: { string }, base: string?): string?
					assert(base ~= nil and #base == 40, "expected trunk base")
					table.insert(seenBases, base)
					return argv[1] .. "@" .. base
				end,
			}
			policy.precheck = precheckConfig
			policy.commands = function(): Peers.Commands
				return {
					run = function(argv: { string }, cwd: string)
						if argv[1] == "base-check" then
							runs += 1
							return { exitcode = 0, stdout = "", stderr = "" }
						end
						return process.run(argv, { cwd = cwd })
					end,
					releaseRunning = Double.returns(false),
					waitForPoll = function() end,
				}
			end
			policy.peers = Host.quiet
			local ok1 = Landing.command(policy, home, { "land", "enqueue", "lane" })
			local ok2 = Landing.command(policy, home, { "land", "enqueue", "lane" })
			expect(ok1):toBe(true)
			expect(ok2):toBe(true)
			expect(runs):toBe(1)
			expect(seenBases):toEqual({ firstBase, firstBase })
		end
	)

	inDirectory(
		"runs consecutive parallel precheck commands concurrently across serial barriers",
		"precheck-parallel",
		function(home)
			local repo, tree = home .. "/repo", home .. "/lane"
			Host.clone(git, home, home .. "/origin", repo)
			git(repo, "commit", "--allow-empty", "-qm", "base")
			git(repo, "push", "-q", "origin", "HEAD:main")
			git(repo, "worktree", "add", "-qb", "work/lane", tree)
			fs.writeStringToFile(tree .. "/story", "edit")
			git(tree, "add", ".")
			git(tree, "commit", "-qm", "story")
			local events: { string } = {}
			local active, maxActive = 0, 0
			local policy = Host.landing(home, "lock", repo, home, tree)
			local precheckConfig: index<Landing.Policy, "precheck"> = {
				pool = { directory = home .. "/slots", limit = 1 },
				commands = function()
					return { { "barrier-setup" }, { "read-a" }, { "read-b" }, { "barrier-end" } }
				end,
				parallel = function(argv: { string }): boolean
					return argv[1]:sub(1, 5) == "read-"
				end,
			}
			policy.precheck = precheckConfig
			policy.commands = function(): Peers.Commands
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
					releaseRunning = Double.returns(false),
					waitForPoll = function() end,
				}
			end
			policy.peers = Host.quiet
			local ok, message = Landing.command(policy, home, { "land", "enqueue", "lane" })
			assert(ok, message)
			expect(maxActive):toBe(2)
			expect(events[1]):toBe("start:barrier-setup")
			expect(events[2]):toBe("end:barrier-setup")
			expect(events[#events - 1]):toBe("start:barrier-end")
			expect(events[#events]):toBe("end:barrier-end")
		end
	)
end)
