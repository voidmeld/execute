--!strict
local fs = require("@std/fs")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local Objectives = require("./lane-objectives")
local Scoped = require("../../extensions/luau/scoped-checks")
local PackageSkills = require("./package-skills")
local Rules = require("./lane-rules")
type NativeHarness = Rules.NativeHarness
type Harness = Rules.Harness
type Policy = Rules.Policy
type Context = Rules.Context
type Deps = Rules.Deps
type Closing = Rules.Closing
type Brief = Rules.Brief
type Run = Rules.Run
local function terminate(closing: { Closing }, deps: Deps)
	local signal = assert(deps.signal, "supply a signal function to close resources")
	if #closing > 0 and deps.wait then
		deps.wait(10)
	end
	for _, entry in closing do
		if entry.identity and deps.identity(entry.pid) == entry.identity then
			signal(entry.pid, "KILL")
		end
	end
end
local PREMISE = "Add a verified: <commit> line naming the trunk commit the follow-up was checked against.\n"
local function readRuns(lanes: Context): { Run }
	local root = lanes.root
	local legacy = lanes.policy.legacyHarness or lanes.deps.primary.engine
	local runs: { Run } = {}
	for line in (Files.readFile(root .. "/runs.tsv") or ""):gmatch("[^\n]+") do
		local name, resource, cap, at, pid, identity, status, engine, exhausted = table.unpack(line:split("\t"))
		assert(
			status == "reported"
				or status == "exited without a report"
				or status == "running"
				or status == "over the cap",
			"invalid lane status: " .. line
		)
		assert((resource == "yes" or resource == "no") and (tonumber(cap) or 0) > 0, "invalid lane limits: " .. line)
		table.insert(runs, {
			lane = {
				name = name,
				report = root .. "/reports/" .. name .. ".txt",
				startedAt = assert(tonumber(at)),
				pid = if pid == "-" then nil else LaneProcess.parsePid(pid),
				status = status,
			},
			resource = resource == "yes",
			cap = assert(tonumber(cap)),
			identity = if identity == "-" then nil else identity,
			engine = engine or legacy,
			legacy = engine == nil,
			requested = exhausted == "continue",
			exhaustedUntil = if exhausted and exhausted ~= "continue" then assert(tonumber(exhausted)) else nil,
		})
	end
	return runs
end
local function latestRuns(runs: { Run }): { [string]: Run }
	local latest: { [string]: Run } = {}
	for _, run in runs do
		latest[run.lane.name] = run
	end
	return latest
end
local function live(run: Run, deps: Deps): boolean
	local pid = run.lane.pid
	return pid ~= nil and run.identity ~= nil and deps.identity(pid) == run.identity
end
local function saveRuns(root: string, runs: { Run })
	local lines: { string } = {}
	for _, run in runs do
		local lane = run.lane
		table.insert(lines, table.concat({
			lane.name,
			if run.resource then "yes" else "no",
			tostring(run.cap),
			tostring(lane.startedAt),
			if lane.pid then tostring(lane.pid) else "-",
			run.identity or "-",
			lane.status,
			run.engine,
			if run.requested then "continue" elseif run.exhaustedUntil then tostring(run.exhaustedUntil) else nil,
		}, "\t") .. "\n")
	end
	Files.writeFile(root .. "/runs.tsv", table.concat(lines))
end
local function observeIdle(root: string, deps: Deps)
	if not deps.idle then
		return
	end
	local file = root .. "/idle.tsv"
	local previous: { [string]: number } = {}
	for line in (Files.readFile(file) or ""):gmatch("[^\n]+") do
		local id, at = line:match("^([^\t]+)\t(%d+)$")
		previous[assert(id)] = assert(tonumber(at))
	end
	local now = deps.now()
	local lines = {}
	for _, item in deps.idle() do
		local since = previous[item.id] or now
		table.insert(lines, ("%s\t%d\n"):format(item.id, since))
		if now - since >= 120 then
			deps.print(item.message .. (" for %ds"):format(now - since))
		end
	end
	Files.writeFile(file, table.concat(lines))
end
local STARTUP_SECONDS = 120
local function startupDeath(file: string, startedAt: number): boolean
	return fs.exists(file) and math.floor(fs.metadata(file).modified:toSeconds()) - startedAt <= STARTUP_SECONDS
end
local function exhaustion(file: string, harness: Harness, now: number): number?
	if not fs.exists(file) then
		return nil
	end
	local metadata = fs.metadata(file)
	local size = metadata.size
	local length = math.min(size, 16384)
	local bytes = buffer.create(length)
	local handle = fs.open(file, "r")
	local count = fs.readIntoBuffer(handle, bytes, size - length, length)
	fs.close(handle)
	local tail = buffer.readstring(bytes, 0, count)
	return harness.exhaustedUntil(tail, math.min(now, math.floor(metadata.modified:toSeconds())))
end
local function waitingLine(primary: NativeHarness, reason: string, briefs: { string }): string
	return ("WAITING for native %s (%s)%s"):format(
		primary.engine,
		reason,
		if #briefs > 0 then ": " .. table.concat(briefs, ", ") else ""
	)
end
local function addWorktree(lanes: Context, name: string)
	local policy, tree = lanes.policy, lanes.trees .. "/" .. name
	local add = { "git", "worktree", "add", "-b", policy.branchPrefix .. name, "--", tree, policy.main }
	lanes.deps.run(if policy.worktreeCommand then policy.worktreeCommand(add) else add, lanes.repo)
end
local function launch(lanes: Context, brief: Brief, harness: Harness, executable: string, deadline: number?): Run
	local policy, root, deps = lanes.policy, lanes.root, lanes.deps
	local name = brief.name
	local tree = lanes.trees .. "/" .. name
	local base = root .. "/reports/" .. name
	local report = base .. ".txt"
	local input = brief.brief
	local instruction: string = if brief.objective
		then Objectives.instruction(brief.objective, root .. "/next/" .. name .. ".txt", policy.resource)
			.. (if policy.premise then PREMISE else "")
		else ""
	if deadline then
		assert(fs.exists(tree), "missing worktree for continuation: " .. tree)
		assert(not fs.exists(report) or fs.metadata(report).size == 0, "report already exists: " .. report)
		instruction ..= "\nContinue from the commits and uncommitted work in this worktree. The original lane cap ends at " .. os.date(
			"!%Y-%m-%d %H:%M:%S UTC",
			deadline
		) .. ".\n"
	else
		assert(not fs.exists(tree), "worktree path already exists: " .. tree)
		assert(not fs.exists(report), "report already exists: " .. report)
		addWorktree(lanes, name)
	end
	local skills = PackageSkills.prompt(fs, tree)
	if skills then
		instruction ..= "\n" .. skills .. "\n"
	end
	if instruction ~= "" then
		input = base .. (if deadline then ".resume" else ".brief")
		Files.writeFile(input, fs.readFileToString(brief.brief) .. instruction)
	end
	local argv = harness.args(
		tree,
		report,
		Rules.api.model(harness.models, brief.model),
		Rules.api.effort(harness.efforts, brief.model, brief.effort)
	)
	if harness.promptFlag then
		table.insert(argv, harness.promptFlag)
		table.insert(argv, fs.readFileToString(input))
	end
	local started = deps.now()
	local redirect = if harness.reportOnStdout
		then [[nohup sh -c 'report=$1; shift; if "$@" >"$report.partial"; then mv "$report.partial" "$report"; else cat "$report.partial"; exit 1; fi' report "$report" "$@" <"$brief" >>"$log" 2>&1]]
		else [[nohup "$@" <"$brief" >"$log" 2>&1]]
	Files.writeFile(root .. "/tick.lock/starting", name .. "\n")
	local pidText = deps.run({
		"/bin/sh",
		"-c",
		"brief=$1; log=$2; report=$3; shift 3; " .. redirect .. " & echo $!",
		"start-lane",
		input,
		base .. ".log",
		report,
		executable,
		table.unpack(argv),
	}, tree)
	local pid = LaneProcess.parsePid(pidText:match("^%s*(%d+)%s*$") or "")
	local identity = deps.identity(pid)
	return {
		lane = { name = name, startedAt = started, report = report, pid = pid, status = "running" },
		cap = brief.cap,
		resource = brief.resource,
		identity = identity,
		engine = harness.engine,
	}
end
local function idleSample(policy: Policy, pid: number, deps: Deps): (string?, { LaneProcess.Entry })
	if deps.cpuTime then
		return deps.cpuTime(pid), {}
	end
	local entries = if deps.tree then deps.tree(pid) else {}
	local allowed = policy.reportedIdleChildren
	local used: { string } = {}
	for _, entry in entries do
		if allowed and entry.pid ~= pid and not Scoped.matches(entry.command, allowed) then
			return nil, {}
		end
		table.insert(used, entry.pid .. "=" .. entry.cpu)
	end
	table.sort(used)
	return if #used > 0 then table.concat(used, " ") else nil, entries
end
local function reapReported(lanes: Context, run: Run, limit: number)
	local deps = lanes.deps
	local pid, identity = run.lane.pid, run.identity
	if not pid or not identity or not deps.signal or not (deps.cpuTime or deps.tree) then
		return
	end
	local file = lanes.root .. "/reports/" .. run.lane.name .. ".cpu"
	local cpu, entries = idleSample(lanes.policy, pid, deps)
	local last, sample = (Files.readFile(file) or ""):match("^(%d+)\n(.*)$")
	local now = deps.now()
	local key = if cpu then table.concat({ tostring(pid), identity, tostring(run.lane.startedAt), cpu }, "\t") else nil
	if not key then
		if last then
			fs.remove(file)
		end
		return
	elseif key ~= sample or now < (tonumber(last) or now) then
		Files.writeFile(file, tostring(now) .. "\n" .. key)
		return
	elseif now - assert(tonumber(last)) < limit then
		return
	end
	local closing: { Closing } = {}
	for _, entry in entries do
		if entry.pid ~= pid then
			table.insert(closing, { pid = entry.pid, identity = deps.identity(entry.pid) })
		end
	end
	if deps.identity(pid) ~= identity or not deps.signal(pid, "TERM") then
		return
	end
	deps.print(
		("ENDING %s: reported helper PID %d%s used no CPU for %ds"):format(
			run.lane.name,
			pid,
			if #closing > 0 then (" and its %d child processes"):format(#closing) else "",
			now - assert(tonumber(last))
		)
	)
	table.insert(closing, 1, { pid = pid, identity = identity })
	for _, entry in closing do
		if entry.identity and deps.identity(entry.pid) == entry.identity then
			terminate(closing, deps)
			return
		end
	end
end
local function pruneContinuations(lanes: Context, runs: { Run })
	local trees, root, deps = lanes.trees, lanes.root, lanes.deps
	local rule = lanes.policy.pruneContinuations
	if not rule or not fs.exists(trees) then
		return
	end
	local settled = LandQueue.enqueuedOrLanded(root .. "/land-queue")
	local notices: { string } = {}
	for name, run in latestRuns(runs) do
		if not run.requested or fs.exists(trees .. "/" .. name) or live(run, deps) then
			continue
		end
		local reason: string? = nil
		local successor = name
		for _ = 0, 8 do
			if settled[successor] == "landed" then
				reason = (if successor == name then "it" else successor) .. " landed"
				break
			end
			successor = Rules.api.relaneName(successor)
		end
		if not reason and rule == "missing" and not fs.exists(root .. "/queue/" .. name .. ".txt") then
			reason = "its brief is gone too"
		end
		if reason then
			run.requested = nil
			table.insert(notices, ("PRUNED %s continuation: it has no worktree and %s"):format(name, reason))
		end
	end
	if #notices == 0 then
		return
	end
	saveRuns(root, runs)
	table.sort(notices)
	for _, line in notices do
		deps.print(line)
	end
end
return {
	terminate = terminate,
	readRuns = readRuns,
	saveRuns = saveRuns,
	latest = latestRuns,
	live = live,
	addWorktree = addWorktree,
	observeIdle = observeIdle,
	startupDeath = startupDeath,
	exhaustion = exhaustion,
	waitingLine = waitingLine,
	launch = launch,
	reapReported = reapReported,
	pruneContinuations = pruneContinuations,
}
