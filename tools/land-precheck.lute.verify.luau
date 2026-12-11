--!strict
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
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
	local function exercise(home: string, allFail: boolean)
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
					otherPids = {},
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
		test.expect(checked):toEqual({ a = 1, b = 1, c = 1, d = 1 })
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
end
