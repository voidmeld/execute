--!strict
local Conflicts = require("./land-conflicts")
local Peers = require("./lane-peers")
local Lanes = require("../../extensions/luau/lanes")
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")

local LandHost = {}
export type Policy = {
	conflicts: Conflicts.Policy,
	timeout: ({ string }) -> number,
	run: (({ string }, process.ProcessRunOptions?) -> process.ProcessResult)?,
	checkEnvironment: { [string]: string }?,
	summary: (string) -> string,
	releaseRunning: () -> boolean,
	beforeCheck: { { string } }?,
	checkOutput: ((string) -> ())?,
	install: { paths: { string }, command: { string } }?,
	beforePush: ((string, string) -> { string })?,
	beforeRelease: ((({ string }) -> process.ProcessResult) -> ())?,
	releaseLog: (Lanes.Landing) -> string,
	releaseOutput: ((string) -> ())?,
	releaseHold: ((string) -> string?)?,
}

local function begins(command: { string }, prefix: { string }): boolean
	for i, value in prefix do
		if command[i] ~= value then
			return false
		end
	end
	return true
end

export type Deps = {
	run: ({ string }, process.ProcessRunOptions?) -> process.ProcessResult,
	releaseRunning: () -> boolean,
	interrupted: () -> boolean,
}

local function real(policy: Policy): Deps
	local interrupted = false
	local signals: { process.Signal } = { "SIGINT", "SIGTERM", "SIGHUP" }
	for _, signal in signals do
		process.onSignal(signal, function()
			interrupted = true
		end)
	end
	return {
		run = policy.run or process.run,
		releaseRunning = policy.releaseRunning,
		interrupted = function()
			return interrupted
		end,
	}
end

function LandHost.new(policy: Policy, config: Lanes.Landing, injected: Deps?): Peers.Commands
	local deps = injected or real(policy)
	local function waitForPoll()
		assert(not deps.interrupted(), "interrupted")
		task.wait(3)
	end
	local function capture(command: { string }, cwd: string, timeout: number?): process.ProcessResult
		if deps.interrupted() then
			local recreate = command[2] == "update-ref" and command[5] == ""
			local reattach = command[2] == "switch" and command[3] == "--"
			local restore = command[2] == "reset" and command[3] == "--hard"
			assert(command[1] == "git" and (command[3] == "--abort" or recreate or reattach or restore), "interrupted")
		end
		local options: process.ProcessRunOptions = { cwd = cwd, timeout = timeout }
		if policy.checkEnvironment and #config.check == #command and begins(command, config.check) then
			local env = table.clone(process.env)
			for name, value in policy.checkEnvironment do
				env[name] = value
			end
			options.env = env
		end
		return deps.run(command, options)
	end
	local function checked(command: { string }, cwd: string): process.ProcessResult
		local result = capture(command, cwd, policy.timeout(command))
		assert(result.ok, table.concat(command, " ") .. ": " .. policy.summary(result.stdout .. "\n" .. result.stderr))
		return result
	end

	local function release(command: { string }, cwd: string, peers: Peers.Source?): process.ProcessResult
		while deps.releaseRunning() do
			waitForPoll()
		end
		local branch = checked({ "git", "branch", "--show-current" }, cwd)
		assert(branch.stdout:match("([^\r\n]+)[\r\n]*$") == config.main, "expected primary main")
		local commit = command[#command]
		local install = policy.install
		local packagesChanged = install
			and checked({ "git", "diff", "--name-only", "HEAD", commit, "--", table.unpack(install.paths) }, cwd).stdout
				~= ""
		local merged = checked({ "git", "merge", "--ff-only", commit }, cwd)
		local head = checked({ "git", "rev-parse", "HEAD" }, cwd)
		assert(head.stdout:match("([^\r\n]+)[\r\n]*$") == commit, "primary moved after landing")
		if install and packagesChanged then
			checked(install.command, cwd)
		end
		if #command == 4 and begins(command, { "git", "merge", "--ff-only" }) then
			return merged
		end
		if policy.beforeRelease then
			policy.beforeRelease(function(argv)
				return capture(argv, cwd, policy.timeout(argv))
			end)
		end
		local log = policy.releaseLog(config)
		fs.createDirectory(assert(log:match("^(.+)/[^/]+$")), { makeParents = true })
		print("SHIP " .. config.branch .. " log=" .. log)
		local function shipSequence(window: string?): process.ProcessResult
			local argv = { "/bin/sh", "-c", 'exec "$@" >"$0" 2>&1', log }
			if window then
				table.insert(argv, "/usr/bin/env")
				table.insert(argv, Peers.SHIP_WINDOW .. "=" .. window)
			end
			table.move(command, 1, #command, #argv + 1, argv)
			return capture(argv, cwd, nil)
		end
		local ship = if peers then Peers.monitorShip(peers, log, shipSequence) else shipSequence(nil)
		if policy.releaseOutput then
			policy.releaseOutput(log)
		end
		if not ship.ok then
			local summary = if policy.releaseHold then policy.releaseHold(log) else nil
			error(("ship failed%s (log %s)"):format(if summary and summary ~= "" then ": " .. summary else "", log), 0)
		end
		return ship
	end
	return {
		run = function(command, cwd, peers)
			local action = command[2]
			if cwd ~= config.repo and command[1] == "git" and action == "rebase" and command[3] ~= "--abort" then
				local function run(argv: { string }): process.ProcessResult
					return capture(argv, cwd, policy.timeout(command))
				end
				local function replay(...: string): process.ProcessResult
					return run({ "/usr/bin/env", "GIT_EDITOR=true", "git", "-c", "rerere.enabled=false", "rebase", ... })
				end
				local result = replay(table.unpack(command, 3))
				while result.exitcode == 1 and Conflicts.resolve(policy.conflicts, cwd, run) do
					result = replay("--continue")
				end
				return result
			elseif
				cwd == config.repo
				and config.release
				and #command == #config.release + 1
				and begins(command, config.release)
			then
				return release(command, cwd, peers)
			elseif #command == #config.check and begins(command, config.check) then
				for _, before in policy.beforeCheck or {} do
					checked(before, cwd)
				end
				local function check()
					local result = checked(command, cwd)
					if policy.checkOutput then
						policy.checkOutput(result.stdout)
					end
					return result
				end
				return if peers then Peers.withPaused(peers, check) else check()
			elseif command[1] == "git" and action == "push" and policy.beforePush then
				local commit = assert(command[#command]:match("^(%x+):"), "expected a checked commit to push")
				checked(policy.beforePush(config.remote, commit), cwd)
			end
			return capture(command, cwd, policy.timeout(command))
		end,
		releaseRunning = deps.releaseRunning,
		waitForPoll = waitForPoll,
	}
end

return LandHost
