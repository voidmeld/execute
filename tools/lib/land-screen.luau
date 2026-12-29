--!strict
local Runner = require("./check-runner")
local Batch = require("./land-batch")
local Failure = require("./land-failure")
local Files = require("./ops-files")
local Markers = require("./lane-markers")
local Peers = require("./lane-peers")
local Reports = require("./lane-reports")
local Slots = require("./ops-slots")
local fs = require("@std/fs")
local json = require("@std/json")
local task = require("@std/task")
local Command = require("./command-result")
export type Entry = Batch.Entry
export type Outcome = Batch.Outcome
export type Decision = Batch.Decision
export type LaneDiff = { name: string, paths: { string } }
export type Config = {
	repo: string,
	worktree: string,
	branch: string,
	main: string,
	remote: string,
	setup: { string },
	check: { string },
	release: { string }?,
}
export type Policy = {
	cache: Runner.Cache?,
	checkName: string?,
	precheck: {
		pool: Slots.Pool,
		identity: ((argv: { string }, base: string?) -> string?)?,
		parallel: ((argv: { string }) -> boolean)?,
		commands: (
			config: Config,
			name: string,
			paths: { string },
			base: string,
			batchSize: number?
		) -> { { string } },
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
	config: (string, string, string?) -> Config,
	lock: (string) -> string,
	queue: (string) -> string,
	commands: (Config) -> Peers.Commands,
	peers: (Config) -> Peers.Source,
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
export type Lane = { config: Config, original: string, upstream: string, head: string }
local function retire(run: ({ string }, string) -> string, config: Config, commit: string)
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
export type Command = ({ string }, string) -> string
local function clean(run: Command, lane: Config): string
	local cwd = lane.worktree
	assert(
		run({ "git", "symbolic-ref", "HEAD" }, cwd) == "refs/heads/" .. lane.branch,
		"worktree must hold " .. lane.branch
	)
	local status = run({ "git", "status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none" }, cwd)
	assert(status == "", "worktree has changes:\n" .. status)
	return run({ "git", "rev-parse", "--verify", "HEAD^{commit}" }, cwd)
end
local function changed(run: Command, from: string, tip: string, worktree: string): { string }
	local paths: { string } = {}
	for path in run({ "git", "diff", "--no-renames", "--name-only", "-z", from, tip }, worktree):gmatch("[^%z]+") do
		table.insert(paths, path)
	end
	return paths
end
local function review(policy: Policy, config: Config, name: string)
	if policy.report then
		local problem = Reports.summaryProblem(policy.report(config.repo, name))
		if problem then
			error(problem, 0)
		end
	end
end
local function step(
	host: Peers.Commands,
	peers: Peers.Source,
	progress: (string) -> (),
	label: string,
	argv: { string },
	cwd: string,
	alone: Runner.Alone?,
	cache: Runner.Cache?,
	identity: string?
)
	local plan = if cache and identity then Runner.plan(cache, cwd, { identity }) else nil
	if plan and #plan.hits > 0 then
		progress("reused " .. label .. ": " .. plan.hits[1])
		return
	end
	local line = table.concat(argv, " ")
	progress(("run %s: %s"):format(label, line))
	local result = Runner.run({
		label = label,
		log = progress,
		load = host.load,
		alone = alone,
		run = function()
			return host.run(argv, cwd, peers)
		end,
	})
	if not Command.passed(result) then
		local detail = line .. ": " .. Runner.detail(result)
		progress(("failed %s: %s"):format(label, Failure.brief(detail)))
		error(detail, 0)
	end
	if plan then
		plan.passed(plan.pending)
	end
	progress("passed " .. label)
end
local function screen(
	policy: Policy,
	config: Config,
	name: string,
	base: string,
	tip: string,
	run: Command,
	host: Peers.Commands,
	peers: Peers.Source,
	progress: (string) -> (),
	alone: Runner.Alone?,
	batchSize: number
)
	local precheck = assert(policy.precheck)
	local paths = changed(run, base, tip, config.worktree)
	local commands = precheck.commands(config, name, paths, base, batchSize)
	local isParallel = precheck.parallel
	local function runOne(command: { string })
		local identity = if precheck.identity then precheck.identity(command, base) else nil
		step(host, peers, progress, "precheck " .. name, command, config.worktree, alone, policy.cache, identity)
	end
	local index = 1
	while index <= #commands do
		if isParallel and isParallel(commands[index]) then
			local finish = index
			while finish < #commands and isParallel(commands[finish + 1]) do
				finish += 1
			end
			if finish == index then
				runOne(commands[index])
			else
				local remaining = finish - index + 1
				local failed: string? = nil
				for pos = index, finish do
					local command = commands[pos]
					task.spawn(function()
						local ok, problem = pcall(runOne, command)
						if not ok and failed == nil then
							failed = tostring(problem)
						end
						remaining -= 1
					end)
				end
				while remaining > 0 do
					task.wait(0.01)
				end
				if failed ~= nil then
					error(failed, 0)
				end
			end
			index = finish + 1
		else
			runOne(commands[index])
			index += 1
		end
	end
	assert(clean(run, config) == tip, "precheck changed the lane commit: " .. name)
end
local function invoke(peers: Peers.Source, commands: Peers.Commands, argv: { string }, cwd: string): string
	local result = commands.run(argv, cwd, peers)
	if not Command.passed(result) then
		error(table.concat(argv, " ") .. ": " .. Runner.detail(result), 0)
	end
	return (result.stdout:gsub("[\r\n]+$", ""))
end
local function screenAtEnqueue(policy: Policy, config: Config, name: string)
	review(policy, config, name)
	if not policy.precheck then
		return
	end
	local host, peers = policy.commands(config), policy.peers(config)
	local function run(argv: { string }, cwd: string): string
		return invoke(peers, host, argv, cwd)
	end
	local tip = clean(run, config)
	local base = run({ "git", "merge-base", config.remote .. "/" .. config.main, tip }, config.worktree)
	screen(policy, config, name, base, tip, run, host, peers, policy.progress or print, nil, 1)
end

return {
	invoke = invoke,
	readPending = readPending,
	writePending = writePending,
	joinReasons = joinReasons,
	launch = launch,
	retire = retire,
	failedDecision = failedDecision,
	short = short,
	clean = clean,
	changed = changed,
	review = review,
	step = step,
	screen = screen,
	screenAtEnqueue = screenAtEnqueue,
}
