--!strict
local Runner = require("./check-runner")
local Batch = require("./land-batch")
local Failure = require("./land-failure")
local Peers = require("./lane-peers")
local Precheck = require("./land-precheck")
local fs = require("@std/fs")
local Command = require("./command-result")
local Base = require("./land-screen")
type Entry = Base.Entry
type Outcome = Base.Outcome
type Decision = Base.Decision
type LaneDiff = Base.LaneDiff
type Policy = Base.Policy
type Lane = Base.Lane
type Command = Base.Command
local readPending = Base.readPending
local writePending = Base.writePending
local joinReasons = Base.joinReasons
local launch = Base.launch
local retire = Base.retire
local failedDecision = Base.failedDecision
local short = Base.short
local clean = Base.clean
local changed = Base.changed
local review = Base.review
local step = Base.step
local screen = Base.screen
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
		if not Command.passed(result) then
			error(table.concat(argv, " ") .. ": " .. Runner.detail(result), 0)
		end
		return (result.stdout:gsub("[\r\n]+$", ""))
	end
	local function run(argv: { string }, cwd: string): string
		return invoke(host, argv, cwd)
	end
	local lanes: { [string]: Lane } = {}
	local holders: { [string]: string } = {}
	local commonDir = { "git", "rev-parse", "--path-format=absolute", "--git-common-dir" }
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
			if not policy.precheck then
				review(policy, config, name)
			end
			assert(run(commonDir, config.worktree) == repoDir, "worktree belongs to another repository")
			local original = clean(run, config)
			lane = { config = config, original = original, upstream = base, head = original }
			lanes[name] = lane
		else
			assert(clean(run, lane.config) == lane.head, "lane moved during landing: " .. name)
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
		lane.head = clean(run, lane.config)
		holders[lane.head] = name
		progress(("rebased %s onto %s as %s"):format(name, short(tip), short(lane.head)))
		return lane.head
	end
	local function selectGroups(names: { string }, from: string, tip: string, worktree: string): { string }
		local paths = changed(run, from, tip, worktree)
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
		return broken
	end
	local function groupStep(covered: { string }, argv: { string }, cwd: string)
		local label = "groups " .. table.concat(covered, ", ")
		local line = table.concat(argv, " ")
		progress(("run %s: %s"):format(label, line))
		local options: Runner.Options = {
			label = label,
			log = progress,
			load = host.load,
			run = function()
				return host.run(argv, cwd, peers)
			end,
			retry = function(failure: Runner.Result): (() -> Runner.Result)?
				local broken = failedGroups(Runner.detail(failure), covered)
				if #covered == 1 then
					return function()
						return host.run(argv, cwd, peers)
					end
				end
				local others: { string } = {}
				for _, name in covered do
					if not table.find(broken, name) then
						table.insert(others, name)
					end
				end
				if #broken == 0 or (#others > 0 and #Runner.plan(policy.cache, cwd, others).pending > 0) then
					return nil
				end
				return function()
					local groups = assert(policy.groups)
					local last = failure
					for _, name in broken do
						local commands = if groups.commands then groups.commands({ name }) else { groups.command(name) }
						assert(#commands > 0, "missing check for " .. name)
						for _, command in commands do
							progress("retry group " .. name)
							last = host.run(command, cwd, peers)
							if not Command.passed(last) then
								return last
							end
						end
					end
					return last
				end
			end,
		}
		local ran, result = pcall(Runner.run, options)
		if ran and Command.passed(result) then
			progress("passed " .. label)
			return
		end
		local detail = if ran then Runner.detail(result) else tostring(result)
		local broken = failedGroups(detail, covered)
		failing = if #broken > 0 then broken else covered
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
		step(host, peers, progress, "setup", first.setup, lane.worktree)
		assert(clean(run, lane) == tip, "setup changed the batch commit")
		step(host, peers, progress, "check", first.check, lane.worktree, nil, policy.cache, policy.checkName)
		local groups = policy.groups
		if groups then
			local plan = Runner.plan(policy.cache, lane.worktree, selectGroups(included, from, tip, lane.worktree))
			local selected = plan.pending
			progress(("groups reused %d, run %d"):format(#plan.hits, #selected))
			progress("groups " .. (if #selected > 0 then table.concat(selected, ", ") else "none"))
			local commands: { { string } } = {}
			local covers: { { string } } = {}
			if groups.commands and #selected > 0 then
				commands = groups.commands(selected)
				assert(#commands > 0, "missing commands for selected groups")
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
				if not groups.commands then
					plan.passed(covers[index])
				end
			end
			if groups.commands and #selected > 0 then
				plan.passed(selected)
			end
		end
		assert(clean(run, lane) == tip, "check changed the batch commit")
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
				table.insert(
					diffs,
					{ name = name, paths = changed(run, lane.upstream, lane.head, lane.config.worktree) }
				)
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
					local current = clean(run, lane.config)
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
		Precheck(precheck.pool, queued, function(name, alone)
			local config = policy.config(home, name)
			review(policy, config, name)
			local tip = apply(name, base)
			screen(policy, config, name, base, tip, run, host, peers, progress, alone, #queued)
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
return landBatch
