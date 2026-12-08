--!strict
local Batch = require("./land-batch")
local Failure = require("./land-failure")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local Lanes = require("../../extensions/luau/lanes")
local Lock = require("./land-lock")
local Markers = require("./lane-markers")
local Peers = require("./lane-peers")
local Reports = require("./lane-reports")
local fs = require("@std/fs")
local json = require("@std/json")
local Land = {}
export type Entry = Batch.Entry
export type Outcome = Batch.Outcome
export type Policy = {
	groups: {
		rules: { { pattern: string, groups: { string } } },
		named: (repo: string, lane: string) -> { string },
		command: (group: string) -> { string },
		impacted: ((worktree: string, paths: { string }) -> { string })?,
		commands: ((groups: { string }) -> { { string } })?,
	}?,
	config: (string, string, string?) -> Lanes.Landing,
	lock: (string) -> string,
	queue: (string) -> string,
	commands: (Lanes.Landing) -> Peers.Commands,
	peers: (Lanes.Landing) -> Peers.Source,
	report: ((repo: string, lane: string) -> string?)?,
	markers: ((repo: string) -> Markers.Directories)?,
}

type Pending = { lane: string, tip: string, reason: string }

local function readPending(directory: string): Pending?
	local text = Files.readFile(directory .. "/pending")
	if not text then
		return nil
	end
	local document = Files.stringFields(text)
	local lane, tip, reason = document.lane, document.tip, document.reason
	assert(lane and tip and reason, "invalid pending release")
	return { lane = lane, tip = tip, reason = reason }
end

local function writePending(directory: string, pending: Pending)
	fs.createDirectory(directory, { makeParents = true })
	Files.writeFile(
		directory .. "/pending",
		json.serialize({ lane = pending.lane, tip = pending.tip, reason = pending.reason })
	)
end

local function joinReasons(first: string?, second: string?): string?
	local joined: { string } = {}
	for _, text in { first or "", second or "" } do
		for reason in text:gmatch("[^;]+") do
			local trimmed: string = reason:match("^%s*(.-)%s*$") or ""
			if trimmed ~= "" and not table.find(joined, trimmed) then
				table.insert(joined, trimmed)
			end
		end
	end
	return if #joined > 0 then table.concat(joined, "; ") else nil
end

local function launch(
	policy: Policy,
	home: string,
	lane: string,
	tip: string,
	reason: string?,
	host: Peers.Commands,
	injected: boolean
): string
	local config = policy.config(home, lane, reason)
	local command = table.clone(assert(config.release, "supply a release command"))
	table.insert(command, tip)
	local target = if injected or not reason then host else policy.commands(config)
	return assert(target.detached, "supply a detach policy").start(command, config.repo)
end

type Lane = { config: Lanes.Landing, original: string, upstream: string, head: string }

local function retire(run: ({ string }, string) -> string, config: Lanes.Landing, commit: string)
	local branch = "refs/heads/" .. config.branch
	assert(run({ "git", "symbolic-ref", "HEAD" }, config.worktree) == branch, "lane branch changed during landing")
	run({ "git", "switch", "--detach" }, config.worktree)
	local deleted = false
	local ok, problem = pcall(function()
		run({ "git", "update-ref", "--no-deref", "-d", branch, commit }, config.repo)
		deleted = true
		run({ "git", "worktree", "remove", "--", config.worktree }, config.repo)
	end)
	if not ok then
		if deleted then
			run({ "git", "update-ref", branch, commit, "" }, config.repo)
		end
		run({ "git", "switch", "--", config.branch }, config.worktree)
		error(problem, 0)
	end
end

local function landBatch(
	policy: Policy,
	home: string,
	entries: { Entry },
	host: Peers.Commands,
	peers: Peers.Source,
	injected: boolean
): Outcome
	local first = policy.config(home, entries[1].name)
	local function invoke(commands: Peers.Commands, argv: { string }, cwd: string): string
		local result = commands.run(argv, cwd, peers)
		local detail = if result.stderr == ""
			then result.stdout
			elseif result.stdout == "" then result.stderr
			else result.stdout .. "\n" .. result.stderr
		assert(result.exitcode == 0, table.concat(argv, " ") .. ": " .. detail)
		return (result.stdout:gsub("[\r\n]+$", ""))
	end
	local function run(argv: { string }, cwd: string): string
		return invoke(host, argv, cwd)
	end
	local lanes: { [string]: Lane } = {}
	local holders: { [string]: string } = {}
	local commonDir = { "git", "rev-parse", "--path-format=absolute", "--git-common-dir" }
	local function clean(lane: Lanes.Landing): string
		local cwd = lane.worktree
		assert(
			run({ "git", "symbolic-ref", "HEAD" }, cwd) == "refs/heads/" .. lane.branch,
			"worktree must hold " .. lane.branch
		)
		local status =
			run({ "git", "status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none" }, cwd)
		assert(status == "", "worktree has changes:\n" .. status)
		return run({ "git", "rev-parse", "--verify", "HEAD^{commit}" }, cwd)
	end

	while not host.detached and host.releaseRunning() do
		host.waitForPoll()
	end
	local repoDir = run(commonDir, first.repo)
	run({ "git", "fetch", "--no-tags", "--", first.remote, "refs/heads/" .. first.main }, first.repo)
	local base = run({ "git", "rev-parse", "--verify", "FETCH_HEAD^{commit}" }, first.repo)

	local function apply(name: string, tip: string): string
		local lane = lanes[name]
		if not lane then
			local config = policy.config(home, name)
			assert(run(commonDir, config.worktree) == repoDir, "worktree belongs to another repository")
			local original = clean(config)
			lane = { config = config, original = original, upstream = base, head = original }
			lanes[name] = lane
		end
		local cwd = lane.config.worktree
		local rebase = { "git", "rebase", "--no-update-refs", "--no-autostash", "--onto", tip, lane.upstream }
		local rebased, problem = pcall(run, rebase, cwd)
		if not rebased then
			local aborted, reason = pcall(run, { "git", "rebase", "--abort" }, cwd)
			error(if aborted then tostring(problem) else tostring(problem) .. "\n" .. tostring(reason), 0)
		end
		lane.upstream = tip
		lane.head = clean(lane.config)
		holders[lane.head] = name
		return lane.head
	end

	local function check(tip: string, included: { string })
		local lane = lanes[assert(holders[tip])].config
		run(first.setup, lane.worktree)
		assert(clean(lane) == tip, "setup changed the batch commit")
		run(first.check, lane.worktree)
		local groups = policy.groups
		if groups then
			local selected: { string } = {}
			local function add(names: { string })
				for _, name in names do
					if not table.find(selected, name) then
						table.insert(selected, name)
					end
				end
			end
			for _, name in included do
				add(groups.named(first.repo, name))
			end
			local paths: { string } = {}
			for path in
				run({ "git", "diff", "--no-renames", "--name-only", "-z", base, tip }, lane.worktree):gmatch("[^%z]+")
			do
				table.insert(paths, path)
			end
			for _, rule in groups.rules do
				for _, path in paths do
					if path:match(rule.pattern) then
						add(rule.groups)
						break
					end
				end
			end
			if groups.impacted then
				add(groups.impacted(lane.worktree, paths))
			end
			local commands: { { string } } = {}
			if groups.commands then
				commands = groups.commands(selected)
			else
				for _, name in selected do
					table.insert(commands, groups.command(name))
				end
			end
			for _, command in commands do
				run(command, lane.worktree)
			end
		end
		assert(clean(lane) == tip, "check changed the batch commit")
	end

	local function publish(tip: string, reason: string?): string?
		run(
			{ "git", "push", "--no-follow-tags", "--", first.remote, tip .. ":refs/heads/" .. first.main },
			lanes[holders[tip]].config.worktree
		)
		local detached = host.detached
		if detached then
			local released, note = pcall(function(): string?
				local pending = readPending(detached.state)
				local combined = joinReasons(pending and pending.reason, reason)
				local running = detached.current()
				if running then
					writePending(detached.state, { lane = entries[1].name, tip = tip, reason = combined or "" })
					detached.record("PENDING " .. tip)
					return "release pending: " .. tip .. " (running: " .. running.log .. ")"
				end
				if pending then
					fs.remove(detached.state .. "/pending")
				end
				local started = launch(policy, home, entries[1].name, tip, combined, host, injected)
				return if started ~= "" then started else nil
			end)
			return if released then note else "release held: " .. tostring(note):gsub("%s+", " ")
		end
		local released, problem = pcall(function()
			local config = policy.config(home, entries[1].name, reason)
			local command = table.clone(assert(config.release, "supply a release command"))
			table.insert(command, tip)
			invoke(if injected or not reason then host else policy.commands(config), command, first.repo)
		end)
		return if released then nil else "release held: " .. tostring(problem):gsub("%s+", " ")
	end

	local outcome = Batch(base, entries, { apply = apply, check = check, publish = publish })
	for index = #outcome.landed, 1, -1 do
		local name = outcome.landed[index]
		local lane = lanes[name]
		local ok, problem = pcall(retire, run, lane.config, lane.head)
		if not ok then
			table.remove(outcome.landed, index)
			outcome.failed[name] = "Pushed " .. outcome.tip .. ". " .. tostring(problem)
		end
	end
	for name, detail in outcome.failed do
		local lane = lanes[name]
		if lane and not detail:find("^Pushed ") then
			local ok, problem = pcall(function()
				if clean(lane.config) ~= lane.original then
					run({ "git", "reset", "--hard", "--quiet", lane.original }, lane.config.worktree)
				end
			end)
			if not ok then
				outcome.failed[name] = detail .. "\nrestore " .. lane.original .. ": " .. tostring(problem)
			end
		end
	end
	return outcome
end

function Land.run(
	policy: Policy,
	home: string,
	entries: { Entry },
	commands: Peers.Commands?,
	peers: Peers.Source?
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
			commands ~= nil
		)
	end)
end

function Land.push(policy: Policy, config: Lanes.Landing, commands: Peers.Commands?): string
	return Lock.with(policy.lock(config.repo), "push", function()
		local host = commands or policy.commands(config)
		while host.releaseRunning() do
			host.waitForPoll()
		end
		local function run(argv: { string }): string
			local result = host.run(argv, config.repo)
			assert(result.exitcode == 0, table.concat(argv, " ") .. ": " .. result.stderr)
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

Land.USAGE = 'usage: land enqueue <lane> ["release reason"] | [--] <lane> ["reason"] [<lane> "reason"]... | push'

function Land.command(policy: Policy, home: string, args: { string }): (boolean, string)
	local action = args[2]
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
			local repo = policy.config(home, lane, reason).repo
			local read = policy.report
			local problem = if read then Reports.summaryProblem(read(repo, lane)) else nil
			if problem then
				error(problem, 0)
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
	local ok, result = pcall(Land.run, policy, home, entries, nil, nil)
	local lines: { string } = {}
	local reported: { [string]: boolean } = {}
	for _, entry in entries do
		local name = entry.name
		if not reported[name] then
			reported[name] = true
			local detail = if ok then result.failed[name] else tostring(result)
			if detail then
				local configured, config = pcall(function()
					return policy.config(home, name, nil)
				end)
				local log = if configured then Failure.record(policy.queue(config.repo), name, detail) else nil
				if configured and policy.markers and not detail:find("^Pushed ") then
					Markers.returned(policy.markers(config.repo), name)
				end
				table.insert(lines, "FAIL " .. name .. ": " .. Failure.summary(detail, log))
			elseif ok then
				table.insert(
					lines,
					"LANDED " .. name .. " " .. result.tip .. (if result.held then " " .. result.held else "")
				)
			end
		end
	end
	return ok and next(result.failed) == nil, table.concat(lines, "\n")
end

return Land
