--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Bdd = require("@verify/src/bdd")
local LandHost = require("./lib/land-host")
local Landing = require("./lib/landing")
local Peers = require("./lib/lane-peers")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")

local PASS = { "/bin/sh", "-c", "exit 0" }
local QUIET: Peers.Source = {
	processes = function()
		return {}
	end,
	pause = function(): (() -> ())?
		return nil
	end,
}

local function never(): boolean
	return false
end

local function git(cwd: string, ...: string): string
	local result = process.run({ "git", ... }, { cwd = cwd })
	assert(result.ok, result.stderr)
	return (result.stdout:gsub("%s+$", ""))
end

type Case = { setup: { string }?, check: { string }?, group: { string }? }

local function land(directory: string, case: Case): (string?, boolean)
	local root = if directory:sub(1, 1) == "/" then directory else tostring(process.cwd()) .. "/" .. directory
	local origin, repo, worktree = root .. "/origin", root .. "/repo", root .. "/lane"
	git(root, "init", "--quiet", "--bare", "--initial-branch=main", origin)
	git(origin, "config", "core.hooksPath", origin .. "/hooks")
	git(root, "init", "--quiet", "--initial-branch=main", repo)
	git(repo, "config", "user.name", "Test")
	git(repo, "config", "user.email", "test@example.com")
	git(repo, "config", "core.hooksPath", repo .. "/.git/hooks")
	git(repo, "remote", "add", "origin", origin)
	git(repo, "commit", "--quiet", "--allow-empty", "-m", "base")
	git(repo, "push", "--quiet", "origin", "main")
	local base = git(origin, "rev-parse", "main")
	git(repo, "worktree", "add", "--quiet", "-b", "work/lane", worktree)
	fs.writeStringToFile(worktree .. "/change", "lane\n")
	git(worktree, "add", "change")
	git(worktree, "commit", "--quiet", "-m", "lane")
	local config: Landing.Config = {
		repo = repo,
		worktree = worktree,
		branch = "work/lane",
		main = "main",
		remote = "origin",
		setup = case.setup or { "true" },
		check = case.check or PASS,
		release = { "git", "merge", "--ff-only" },
	}
	local group = case.group
	local outcome = Landing.run({
		config = function()
			return config
		end,
		commands = function()
			return LandHost.new({
				conflicts = {},
				timeout = function()
					return 60
				end,
				summary = function(text)
					return text
				end,
				releaseRunning = never,
				releaseLog = function()
					return root .. "/release.log"
				end,
			}, config, { run = process.run, releaseRunning = never, interrupted = never })
		end,
		peers = function()
			return QUIET
		end,
		lock = function()
			return root .. "/lock"
		end,
		queue = function()
			return root .. "/queue"
		end,
		groups = if group
			then {
				rules = { { pattern = "^change$", groups = { "one" } } },
				named = function(): { string }
					return {}
				end,
				command = function()
					return group
				end,
			}
			else nil,
	}, root, { { name = "lane" } })
	return outcome.failed.lane, git(origin, "rev-parse", "main") ~= base
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("a landing whose command dies", function()
		local function holds(label: string, case: Case, reason: string)
			test.it(label, function()
				Temporary.run(Temporary.root(), "killed-landing", function(directory)
					local failure, pushed = land(directory, case)
					expect(pushed):toBe(false)
					expect(failure or "landed"):toContain(reason)
					return true
				end)
			end)
		end
		local killed = { "/bin/sh", "-c", "echo partial; kill -KILL $$" }
		holds("does not push after the check is killed", { check = killed }, "ended by signal 9")
		holds("does not push after a selected group is killed", { group = killed }, "ended by signal 9")
		holds("does not push after setup is killed", { setup = killed }, "ended by signal 9")
		holds("does not push after the check crashes", {
			check = { "/bin/sh", "-c", "kill -SEGV $$; sleep 1" },
		}, "ended by signal 11")

		test.it("pushes the same lane when every command passes", function()
			Temporary.run(Temporary.root(), "passing-landing", function(directory)
				local failure, pushed = land(directory, { group = PASS })
				expect(failure):toBe(nil)
				expect(pushed):toBe(true)
				return true
			end)
		end)
	end)
end
