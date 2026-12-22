--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Bdd = require("@verify/src/bdd")
local LandHost = require("./lib/land-host")
local Landing = require("./lib/landing")
local Peers = require("./lib/lane-peers")
local Queue = require("./lib/land-queue")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")

local PASS = { "/bin/sh", "-c", "exit 0" }
local KILLED = { "/bin/sh", "-c", "echo partial; kill -KILL $$" }
local CRASHED = { "/bin/sh", "-c", "kill -SEGV $$; sleep 1" }
local STUCK = "echo partial; trap 'exit 0' TERM; sleep 6 & wait"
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

type Case = {
	setup: { string }?,
	check: { string }?,
	group: { string }?,
	beforeCheck: { string }?,
	beforePush: { string }?,
	install: { string }?,
	push: string?,
}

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
	if case.push then
		fs.createDirectory(repo .. "/.git/hooks", { makeParents = true })
		fs.writeStringToFile(repo .. "/.git/hooks/pre-push", "#!/bin/sh\n" .. case.push .. "\n")
		assert(process.run({ "chmod", "+x", repo .. "/.git/hooks/pre-push" }).ok)
	end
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
				timeout = function(command)
					return if command[3] == STUCK then 0.5 else 60
				end,
				beforeCheck = if case.beforeCheck then { case.beforeCheck } else nil,
				beforePush = function()
					return case.beforePush or PASS
				end,
				install = if case.install then { paths = { "change" }, command = case.install } else nil,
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
	return outcome.failed.lane or outcome.held, git(origin, "rev-parse", "main") ~= base
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("a landing whose command dies", function()
		local function holds(label: string, case: Case, reason: string, lands: boolean?)
			test.it(label, function()
				Temporary.run(Temporary.root(), "killed-landing", function(directory)
					local failure, pushed = land(directory, case)
					expect(pushed):toBe(lands == true)
					expect(failure or "landed"):toContain(reason)
					return true
				end)
			end)
		end
		local endings: { { name: string, command: { string }, reason: string } } = {
			{ name = "is killed", command = KILLED, reason = "ended by signal 9" },
			{ name = "crashes", command = CRASHED, reason = "ended by signal 11" },
			{
				name = "exits 0 when its time limit ends it",
				command = { "/bin/sh", "-c", STUCK },
				reason = "timed out",
			},
		}
		for _, ending in endings do
			local command, reason = ending.command, ending.reason
			holds("does not push after the check " .. ending.name, { check = command }, reason)
			holds("does not push after a selected group " .. ending.name, { group = command }, reason)
			holds("does not push after setup " .. ending.name, { setup = command }, reason)
			holds("does not push after a step before the check " .. ending.name, { beforeCheck = command }, reason)
			holds("does not push after a step before the push " .. ending.name, { beforePush = command }, reason)
			holds("reports a package install that " .. ending.name, { install = command }, reason, true)
		end

		test.it("does not count a push that was killed before it sent anything, and keeps the lane", function()
			Temporary.run(Temporary.root(), "killed-push", function(directory)
				local failure, pushed = land(directory, { push = "kill -KILL $PPID" })
				expect(pushed):toBe(false)
				expect(failure or "landed"):toContain("ended by signal 9")
				expect(fs.exists(directory .. "/lane/change")):toBe(true)
				expect(git(directory .. "/repo", "branch", "--list", "work/lane")):toContain("work/lane")
				return true
			end)
		end)

		test.it("finds lost pushes in the queue's own record with the documented command", function()
			Temporary.run(Temporary.root(), "lost-push", function(directory)
				land(directory, {})
				local repo = directory .. "/repo"
				local kept = git(repo, "rev-parse", "origin/main")
				local lost = git(repo, "commit-tree", "HEAD^{tree}", "-m", "lost", "-p", kept)
				local logged = git(repo, "commit-tree", "HEAD^{tree}", "-m", "logged", "-p", kept)
				local queue = directory .. "/lost-queue"
				for _, lane in { "kept", "lost", "broken" } do
					Queue.enqueue(queue, lane)
				end
				Queue.drain(queue, repo, function()
					return ("LANDED kept %s\nLANDED lost %s release held: ship failed\nFAIL broken: failed check"):format(
						kept,
						lost
					)
				end, function() end)
				fs.writeStringToFile(directory .. "/saved.log", ("passed check\nLANDED logged %s\n"):format(logged))
				local guide = fs.readFileToString("docs/UPGRADING.md")
				local section = assert(guide:match("### Find landings that passed by mistake.-```sh\n(.-)```"))
				local command, replaced = section:gsub("<log>%.%.%.", function(_: string): string
					return "../lost-queue/results ../saved.log"
				end)
				expect(replaced):toBe(1)
				local result = process.run({ "/bin/sh", "-c", command }, { cwd = repo })
				expect(result.stdout):toBe(("missing: lost %s\nmissing: logged %s\n"):format(lost, logged))
				expect(result.exitcode):toBe(0)
				return true
			end)
		end)

		test.it("pushes the same lane when every command passes", function()
			Temporary.run(Temporary.root(), "passing-landing", function(directory)
				local failure, pushed = land(directory, {
					group = PASS,
					beforeCheck = PASS,
					beforePush = PASS,
					install = PASS,
				})
				expect(failure):toBe(nil)
				expect(pushed):toBe(true)
				return true
			end)
		end)
	end)
end
