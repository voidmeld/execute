--!strict
local Failure = require("./land-failure")
local LandQueue = require("./land-queue")
local Lock = require("./land-lock")
local Markers = require("./lane-markers")
local Peers = require("./lane-peers")
local fs = require("@std/fs")
local io = require("@std/io")
local Command = require("./command-result")
local Base = require("./land-screen")
export type Entry = Base.Entry
export type Outcome = Base.Outcome
export type Decision = Base.Decision
export type LaneDiff = Base.LaneDiff
export type Config = Base.Config
export type Policy = Base.Policy
type Command = Base.Command
local readPending = Base.readPending
local launch = Base.launch
local screenAtEnqueue = Base.screenAtEnqueue
local Land = {}
local landBatch = require("./land-integrate")
function Land.run(
	policy: Policy,
	home: string,
	entries: { Entry },
	commands: Peers.Commands?,
	peers: Peers.Source?,
	decided: ((Decision) -> ())?
): Outcome
	assert(#entries > 0, "nothing to land")
	local first = policy.config(home, entries[1].name)
	local names: { string } = {}
	for _, entry in entries do
		policy.config(home, entry.name)
		table.insert(names, entry.name)
	end
	return Lock.with(policy.lock(first.repo), table.concat(names, " "), function()
		return landBatch(
			policy,
			home,
			entries,
			commands or policy.commands(first),
			peers or policy.peers(first),
			commands ~= nil,
			decided
		)
	end)
end
function Land.push(policy: Policy, config: Config, commands: Peers.Commands?): string
	return Lock.with(policy.lock(config.repo), "push", function()
		local host = commands or policy.commands(config)
		while host.releaseRunning() do
			host.waitForPoll()
		end
		local function run(argv: { string }): string
			local result = host.run(argv, config.repo)
			assert(Command.passed(result), table.concat(argv, " ") .. ": " .. result.stderr)
			return (result.stdout:gsub("[\r\n]+$", ""))
		end
		local main = "refs/heads/" .. config.main
		local function cleanHead(): string
			assert(run({ "git", "symbolic-ref", "HEAD" }) == main, "expected primary main")
			assert(run({ "git", "status", "--porcelain" }) == "", "primary has uncommitted changes")
			return run({ "git", "rev-parse", "HEAD" })
		end
		local commit = cleanHead()
		run(config.check)
		assert(cleanHead() == commit, "primary moved during guardrails")
		run({ "git", "push", "--no-follow-tags", "--", config.remote, commit .. ":" .. main })
		return commit
	end)
end
function Land.settle(policy: Policy, home: string, token: string, commands: Peers.Commands?): string
	local first = policy.config(home, "release")
	return Lock.with(policy.lock(first.repo), "release-done", function()
		local host = commands or policy.commands(first)
		local detached = assert(host.detached, "supply a detach policy")
		local found, hold = detached.finish(token)
		if not found then
			return "STALE " .. token
		end
		local pending = readPending(detached.state)
		if not pending then
			return hold or "RELEASED " .. token
		end
		fs.remove(detached.state .. "/pending")
		local ok, note = pcall(
			launch,
			policy,
			home,
			pending.lane,
			pending.tip,
			if pending.reason ~= "" then pending.reason else nil,
			host,
			commands ~= nil
		)
		if not ok then
			local failure = "release held: " .. tostring(note):gsub("%s+", " ")
			detached.record("HELD " .. pending.tip .. " " .. failure)
			return failure
		end
		return if note ~= "" then note else "RELEASED " .. token
	end)
end
function Land.strays(git: (argv: { string }, cwd: string) -> string, worktree: string): { string }
	local tracked: { [string]: boolean } = {}
	local paths: { string } = {}
	for path in git({ "git", "ls-files", "-z", "--cached" }, worktree):gmatch("[^%z]+") do
		tracked[path] = true
		table.insert(paths, path)
	end
	for path in git({ "git", "ls-files", "-z", "--others", "--exclude-standard" }, worktree):gmatch("[^%z]+") do
		table.insert(paths, path)
	end
	local found: { string } = {}
	for _, path in paths do
		if path:sub(-2) == "-e" and tracked[path:sub(1, -3)] and not table.find(found, path) then
			table.insert(found, path)
		end
	end
	table.sort(found)
	return found
end

Land.USAGE =
	'usage: land enqueue <lane> ["release reason"] | hold <lane> | front <lane> | [--] <lane> ["reason"] [<lane> "reason"]... | push'
function Land.command(policy: Policy, home: string, args: { string }): (boolean, string)
	local action = args[2]
	if action == "hold" or action == "front" then
		local lane = args[3]
		if #args ~= 3 or not lane:match("^[%w][%w_%.%-]*$") then
			return false, Land.USAGE
		end
		local ok, result = pcall(function(): string
			local queue = policy.queue(policy.config(home, lane, nil).repo)
			if action == "hold" then
				return ("HOLD %s: it lands alone in the next batch, and every other entry waits until it is decided"):format(
					LandQueue.hold(queue, lane)
				)
			end
			return ("FRONT %s: it goes ahead of every waiting entry that is not held"):format(
				LandQueue.front(queue, lane)
			)
		end)
		return ok, if ok then result else "FAIL " .. lane .. ": " .. tostring(result)
	end
	if action == "release-done" then
		local token = args[3]
		if #args ~= 3 or not token:match("^[%w][%w_%.%-]*$") then
			return false, Land.USAGE
		end
		local ok, result = pcall(Land.settle, policy, home, token, nil)
		return ok, tostring(result)
	end
	if action == "enqueue" or action == "push" then
		local lane, reason = args[3], args[4]
		if if action == "push" then #args ~= 2 else not lane or #args > 4 then
			return false, Land.USAGE
		end
		local ok, result = pcall(function()
			if action == "push" then
				local config = policy.config(home, "push")
				return "PUSHED " .. config.main .. " " .. Land.push(policy, config)
			end
			if not lane:match("^[%w][%w_%.%-]*$") then
				error("invalid lane name", 0)
			end
			local config = policy.config(home, lane, reason)
			local repo = config.repo
			local queue = policy.queue(repo)
			if policy.precheck then
				assert(
					not LandQueue.laneState(queue, lane).running,
					lane .. " is landing now; wait until its batch is decided"
				)
			end
			local screened, detail = pcall(screenAtEnqueue, policy, config, lane)
			if not screened then
				local failure = tostring(detail)
				local log = Failure.record(queue, lane, failure)
				error(Failure.summary(failure, log), 0)
			end
			local strays = if policy.git then Land.strays(policy.git, config.worktree) else {}
			if #strays > 0 then
				error(
					("stray sed backup files beside tracked files in %s: %s; remove them from the worktree and the lane's commits, then enqueue again"):format(
						config.worktree,
						table.concat(strays, ", ")
					),
					0
				)
			end
			local queued = "QUEUED " .. LandQueue.enqueue(policy.queue(repo), lane, reason)
			if policy.markers then
				Markers.queued(policy.markers(repo), lane)
			end
			return queued
		end)
		return ok, if ok then result else "FAIL " .. tostring(lane or action) .. ": " .. tostring(result)
	end
	local entries: { Entry } = {}
	for index = if action == "--" then 3 else 2, #args, 2 do
		local name, reason = args[index], args[index + 1]
		if not name:match("^[%w][%w_%.%-]*$") then
			return false, Land.USAGE
		end
		table.insert(entries, { name = name, reason = if reason == "" then nil else reason })
	end
	if #entries == 0 then
		return false, Land.USAGE
	end
	local write = policy.progress or function(line: string)
		io.write(line .. "\n")
	end
	local stamped = table.clone(policy)
	stamped.progress = function(line: string)
		write(os.date("!%H:%M:%SZ ") .. line)
	end
	local lines: { string } = {}
	local reported: { [string]: boolean } = {}
	local function report(name: string, detail: string?, tip: string?, note: string?)
		if reported[name] then
			return
		end
		reported[name] = true
		local line = "LANDED " .. name .. " " .. (tip or "") .. (if note then " " .. note else "")
		if detail then
			local configured, config = pcall(function()
				return policy.config(home, name, nil)
			end)
			local log = if configured then Failure.record(policy.queue(config.repo), name, detail) else nil
			if configured and policy.markers and not detail:find("^Pushed ") then
				Markers.returned(policy.markers(config.repo), name)
			end
			line = "FAIL " .. name .. ": " .. Failure.summary(detail, log)
		end
		table.insert(lines, line)
		write(line)
	end
	local ok, result = pcall(Land.run, stamped, home, entries, nil, nil, function(decision: Decision)
		report(decision.name, decision.failure, decision.tip, decision.note)
	end)
	for _, entry in entries do
		local name = entry.name
		if ok then
			report(name, result.failed[name], result.tips[name] or result.tip, result.notes[name])
		else
			report(name, tostring(result), nil, nil)
		end
	end
	return ok and next(result.failed) == nil, table.concat(lines, "\n")
end
return Land
