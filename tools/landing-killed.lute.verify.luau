--!strict
local Double = require("./test-double")
local Host = require("./test-host")
local Landings = require("./test-landing")
local fs = require("@std/fs")
local process = require("@std/process")
local LandHost = require("./lib/land-host")
local Landing = require("./lib/landing")
local Queue = require("./lib/land-queue")
local spec = require("./spec")
local PASS = { "/bin/sh", "-c", "exit 0" }
local KILLED = { "/bin/sh", "-c", "echo partial; kill -KILL $$" }
local CRASHED = { "/bin/sh", "-c", "kill -SEGV $$; sleep 1" }
local STUCK = "echo partial; trap 'exit 0' TERM; sleep 6 & wait"
local never = Double.returns(false)
local git = Host.git(process.run)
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
	Host.clone(git, root, origin, repo)
	git(origin, "config", "core.hooksPath", origin .. "/hooks")
	git(repo, "config", "core.hooksPath", repo .. "/.git/hooks")
	git(repo, "commit", "--quiet", "--allow-empty", "-m", "base")
	git(repo, "push", "--quiet", "origin", "main")
	local base = git(origin, "rev-parse", "main")
	if case.push then
		fs.createDirectory(repo .. "/.git/hooks", { makeParents = true })
		fs.writeStringToFile(repo .. "/.git/hooks/pre-push", "#!/bin/sh\n" .. case.push .. "\n")
		assert(process.run({ "chmod", "+x", repo .. "/.git/hooks/pre-push" }).ok)
	end
	Landings.lane(git, repo, worktree, "lane", "change")
	local config = Landings.config(repo, worktree, "work/lane")
	config.setup = case.setup or config.setup
	config.check = case.check or PASS
	local group = case.group
	local policy = Host.landing(root, "lock", repo, root)
	policy.config = Double.returns(config)
	policy.commands = function()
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
			releaseLog = Double.returns(root .. "/release.log"),
		}, config, { run = process.run, releaseRunning = never, interrupted = never })
	end
	policy.peers = Host.quiet
	policy.groups = if group
		then {
			rules = { { pattern = "^change$", groups = { "one" } } },
			named = function(): { string }
				return {}
			end,
			command = Double.returns(group),
		}
		else nil
	local outcome = Landing.run(policy, root, { { name = "lane" } })
	return outcome.failed.lane or outcome.held, git(origin, "rev-parse", "main") ~= base
end
return spec(function(_, expect, describe, inDirectory)
	describe("a landing whose command dies", function()
		local function holds(label: string, case: Case, reason: string, lands: boolean?)
			inDirectory(label, "killed-landing", function(directory)
				local failure, pushed = land(directory, case)
				expect(pushed):toBe(lands == true)
				expect(failure or "landed"):toContain(reason)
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
		inDirectory(
			"does not count a push that was killed before it sent anything, and keeps the lane",
			"killed-push",
			function(directory)
				local failure, pushed = land(directory, { push = "kill -KILL $PPID" })
				expect(pushed):toBe(false)
				expect(failure or "landed"):toContain("ended by signal 9")
				expect(fs.exists(directory .. "/lane/change")):toBe(true)
				expect(git(directory .. "/repo", "branch", "--list", "work/lane")):toContain("work/lane")
			end
		)
		inDirectory(
			"finds lost pushes in the queue's own record with the documented command",
			"lost-push",
			function(directory)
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
			end
		)
		inDirectory("pushes the same lane when every command passes", "passing-landing", function(directory)
			local failure, pushed =
				land(directory, { group = PASS, beforeCheck = PASS, beforePush = PASS, install = PASS })
			expect(failure):toBe(nil)
			expect(pushed):toBe(true)
		end)
	end)
end)
