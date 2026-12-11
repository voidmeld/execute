--!strict
local Batch = require("./land-batch")
local Failure = require("./land-failure")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local Lanes = require("../../extensions/luau/lanes")
local Lock = require("./land-lock")
local Markers = require("./lane-markers")
local Peers = require("./lane-peers")
local Precheck = require("./land-precheck")
local Reports = require("./lane-reports")
local Slots = require("./ops-slots")
local fs = require("@std/fs")
local io = require("@std/io")
local json = require("@std/json")
local Land = {}
export type Entry = Batch.Entry
export type Outcome = Batch.Outcome
export type Decision = Batch.Decision
export type LaneDiff = { name: string, paths: { string } }
export type Policy = {
	precheck: {
		pool: Slots.Pool,
		commands: (config: Lanes.Landing, name: string, paths: { string }, base: string) -> { { string } },
	}?,
	groups: {
		rules: { { pattern: string, groups: { string } } },
		named: (repo: string, lane: string) -> { string },
		command: (group: string) -> { string },
		impacted: ((worktree: string, paths: { string }, from: string, tip: string) -> { string })?,
		commands: ((groups: { string }) -> { { string } })?,
		failed: ((detail: string) -> { string })?,
	}?,
	suspects: ((problem: string, lanes: { LaneDiff }) -> { string })?,
	progress: ((line: string) -> ())?,
	config: (string, string, string?) -> Lanes.Landing,
	lock: (string) -> string,
	queue: (string) -> string,
	commands: (Lanes.Landing) -> Peers.Commands,
	peers: (Lanes.Landing) -> Peers.Source,
	report: ((repo: string, lane: string) -> string?)?,
	markers: ((repo: string) -> Markers.Directories)?,
	git: ((argv: { string }, cwd: string) -> string)?,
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

local function failedDecision(name: string, failure: string): Decision
	return { name = name, failure = failure }
end

local function short(commit: string): string
	return commit:sub(1, 12)
end

local function output(result: Peers.Result): string
	return if result.stderr == ""
		then result.stdout
		elseif result.stdout == "" then result.stderr
		else result.stdout .. "\n" .. result.stderr
end

local function landBatch(
	policy: Policy,
	home: string,
	entries: { Entry },
	host: Peers.Commands,
	peers: Peers.Source,
	injected: boolean,
	decided: ((Decision) -> ())?
): Outcome
	local first = policy.config(home, entries[1].name)
	local function progress(line: string)
		if policy.progress then
			policy.progress(line)
		end
	end
	local function invoke(commands: Peers.Commands, argv: { string }, cwd: string): string
		local result = commands.run(argv, cwd, peers)
		if result.exitcode ~= 0 then
			error(table.concat(argv, " ") .. ": " .. output(result), 0)
		end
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
	run({
		"git",
		"fetch",
		"--no-tags",
		"--",
		first.remote,
		"+refs/heads/" .. first.main .. ":refs/execute/landing/trunk",
	}, first.repo)
	local base = run({ "git", "rev-parse", "--verify", "refs/execute/landing/trunk^{commit}" }, first.repo)
	local queued: { string } = {}
	for _, entry in entries do
		if not table.find(queued, entry.name) then
			table.insert(queued, entry.name)
		end
	end
	progress(("landing %s onto %s %s"):format(table.concat(queued, ", "), first.main, short(base)))

	local function apply(name: string, tip: string): string
		local lane = lanes[name]
		if not lane then
			local config = policy.config(home, name)
			assert(run(commonDir, config.worktree) == repoDir, "worktree belongs to another repository")
			local original = clean(config)
			lane = { config = config, original = original, upstream = base, head = original }
			lanes[name] = lane
		else
			assert(clean(lane.config) == lane.head, "lane moved during landing: " .. name)
			if lane.upstream == tip then
				holders[lane.head] = name
				return lane.head
			end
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
		progress(("rebased %s onto %s as %s"):format(name, short(tip), short(lane.head)))
		return lane.head
	end

	local function changed(from: string, tip: string, worktree: string): { string }
		local paths: { string } = {}
		for path in run({ "git", "diff", "--no-renames", "--name-only", "-z", from, tip }, worktree):gmatch("[^%z]+") do
			table.insert(paths, path)
		end
		return paths
	end

	local function selectGroups(names: { string }, from: string, tip: string, worktree: string): { string }
		local paths = changed(from, tip, worktree)
		local groups = assert(policy.groups)
		local selected: { string } = {}
		local function add(found: { string })
			for _, name in found do
				if not table.find(selected, name) then
					table.insert(selected, name)
				end
			end
		end
		for _, name in names do
			add(groups.named(first.repo, name))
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
			add(groups.impacted(worktree, paths, from, tip))
		end
		return selected
	end

	local function step(label: string, argv: { string }, cwd: string)
		progress(("run %s: %s"):format(label, table.concat(argv, " ")))
		local ok, problem = pcall(run, argv, cwd)
		if not ok then
			progress(("failed %s: %s"):format(label, Failure.brief(tostring(problem))))
			error(problem, 0)
		end
		progress("passed " .. label)
	end

	local failing: { string }? = nil
	local function failedGroups(detail: string, covered: { string }): { string }
		local groups = assert(policy.groups)
		local reported = if groups.failed then groups.failed(detail) else Failure.names(detail).shards
		local broken: { string } = {}
		for _, name in reported do
			if table.find(covered, name) and not table.find(broken, name) then
				table.insert(broken, name)
			end
		end
		return if #broken > 0 then broken else covered
	end

	local function groupStep(covered: { string }, argv: { string }, cwd: string)
		local label = "groups " .. table.concat(covered, ", ")
		local line = table.concat(argv, " ")
		progress(("run %s: %s"):format(label, line))
		local ran, result = pcall(host.run, argv, cwd, peers)
		if ran and result.exitcode == 0 then
			progress("passed " .. label)
			return
		end
		local detail = if ran then output(result) else tostring(result)
		failing = failedGroups(detail, covered)
		progress(("failed %s: %s"):format(label, Failure.brief(detail)))
		for _, entry in Failure.shardLines(detail) do
			progress(entry)
		end
		error(if ran then line .. ": " .. detail else detail, 0)
	end

	local function check(tip: string, included: { string }, from: string)
		failing = nil
		local lane = lanes[assert(holders[tip])].config
		progress(("check %s at %s since %s"):format(table.concat(included, ", "), short(tip), short(from)))
		step("setup", first.setup, lane.worktree)
		assert(clean(lane) == tip, "setup changed the batch commit")
		step("check", first.check, lane.worktree)
		local groups = policy.groups
		if groups then
			local selected = selectGroups(included, from, tip, lane.worktree)
			progress("groups " .. (if #selected > 0 then table.concat(selected, ", ") else "none"))
			local commands: { { string } } = {}
			local covers: { { string } } = {}
			if groups.commands then
				commands = groups.commands(selected)
				for _ in commands do
					table.insert(covers, selected)
				end
			else
				for _, name in selected do
					table.insert(commands, groups.command(name))
					table.insert(covers, { name })
				end
			end
			for index, command in commands do
				groupStep(covers[index], command, lane.worktree)
			end
		end
		assert(clean(lane) == tip, "check changed the batch commit")
	end

	local laneGroups: { [string]: { string } } = {}
	local function groupsOf(name: string): { string }
		local lane = lanes[name]
		local found = laneGroups[lane.head]
		if not found then
			local worktree = lane.config.worktree
			found = selectGroups({ name }, lane.upstream, lane.head, worktree)
			laneGroups[lane.head] = found
		end
		return found
	end

	local function suspects(problem: string, included: { string }): { string }
		if policy.suspects then
			local diffs: { LaneDiff } = {}
			for _, name in included do
				local lane = lanes[name]
				table.insert(diffs, { name = name, paths = changed(lane.upstream, lane.head, lane.config.worktree) })
			end
			local matched = policy.suspects(problem, diffs)
			if #matched > 0 then
				return matched
			end
		end
		local broken = failing
		if not policy.groups or not broken then
			return {}
		end
		local found: { string } = {}
		for _, name in included do
			for _, group in groupsOf(name) do
				if table.find(broken, group) then
					table.insert(found, name)
					break
				end
			end
		end
		progress(
			("failed groups %s map to %s"):format(
				table.concat(broken, ", "),
				if #found > 0 then table.concat(found, ", ") else "no lane"
			)
		)
		return found
	end

	local releaseLane = entries[1].name
	local function publish(tip: string, reason: string?): string?
		run(
			{ "git", "push", "--no-follow-tags", "--", first.remote, tip .. ":refs/heads/" .. first.main },
			lanes[holders[tip]].config.worktree
		)
		progress(("pushed %s to %s"):format(short(tip), first.main))
		local detached = host.detached
		if detached then
			local released, note = pcall(function(): string?
				local pending = readPending(detached.state)
				local combined = joinReasons(pending and pending.reason, reason)
				local running = detached.current()
				if running then
					writePending(detached.state, { lane = releaseLane, tip = tip, reason = combined or "" })
					detached.record("PENDING " .. tip)
					return "release pending: " .. tip .. " (running: " .. running.log .. ")"
				end
				if pending then
					fs.remove(detached.state .. "/pending")
				end
				local started = launch(policy, home, releaseLane, tip, combined, host, injected)
				return if started ~= "" then started else nil
			end)
			return if released then note else "release held: " .. tostring(note):gsub("%s+", " ")
		end
		local released, problem = pcall(function()
			local config = policy.config(home, releaseLane, reason)
			local command = table.clone(assert(config.release, "supply a release command"))
			table.insert(command, tip)
			invoke(if injected or not reason then host else policy.commands(config), command, first.repo)
		end)
		return if released then nil else "release held: " .. tostring(problem):gsub("%s+", " ")
	end

	local settled: { [string]: string } = {}
	local function settle(decision: Decision)
		local name = decision.name
		local lane = lanes[name]
		local failure = decision.failure
		local tip = decision.tip
		local detail: string? = nil
		if failure then
			detail = failure
			if lane and not failure:find("^Pushed ") then
				local ok, problem = pcall(function()
					local current = clean(lane.config)
					if current ~= lane.original then
						assert(current == lane.head, "lane moved during landing: " .. name)
						run({ "git", "reset", "--hard", "--quiet", lane.original }, lane.config.worktree)
					end
				end)
				if not ok then
					detail = failure .. "\nrestore " .. lane.original .. ": " .. tostring(problem)
					settled[name] = detail
				end
			end
		elseif lane and tip then
			local ok, problem = pcall(retire, run, lane.config, lane.head)
			if not ok then
				detail = "Pushed " .. tip .. ". " .. tostring(problem)
				settled[name] = detail
			end
		end
		local notify = decided
		if notify then
			local final = if detail then failedDecision(name, detail) else decision
			pcall(function()
				notify(final)
			end)
		end
	end

	local candidates = entries
	local precheck = policy.precheck
	if precheck then
		Precheck(precheck.pool, queued, function(name)
			local tip = apply(name, base)
			local config = lanes[name].config
			local paths = changed(base, tip, config.worktree)
			for _, command in precheck.commands(config, name, paths, base) do
				step("precheck " .. name, command, config.worktree)
			end
			assert(clean(config) == tip, "precheck changed the lane commit: " .. name)
		end, function(name, detail)
			settle(failedDecision(name, detail))
			settled[name] = settled[name] or detail
		end)
		candidates = {}
		for _, entry in entries do
			if not settled[entry.name] then
				table.insert(candidates, entry)
			end
		end
		if candidates[1] then
			releaseLane = candidates[1].name
		end
	end

	local outcome = Batch(base, candidates, {
		apply = apply,
		check = check,
		publish = publish,
		suspects = suspects,
		decided = settle,
		progress = progress,
	})
	for index = #outcome.landed, 1, -1 do
		local name = outcome.landed[index]
		if settled[name] then
			table.remove(outcome.landed, index)
			outcome.tips[name] = nil
			outcome.notes[name] = nil
		end
	end
	for name, detail in settled do
		outcome.failed[name] = detail
	end
	return outcome
end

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
			local read = policy.report
			local problem = if read then Reports.summaryProblem(read(repo, lane)) else nil
			if problem then
				error(problem, 0)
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
