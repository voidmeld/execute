--!strict
local Command = require("./command-result")
local fs = require("@std/fs")
local process = require("@std/process")
local Peers = require("./lane-peers")
local hygiene = require("./lane-hygiene-host")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local Load = require("./host-load")
local waitForLane = require("./lane-wait")
local Hygiene = require("../../extensions/luau/lane-hygiene")
local Objectives = require("./lane-objectives")
local Reports = require("./lane-reports")
local Scoped = require("../../extensions/luau/scoped-checks")
local PackageSkills = require("./package-skills")
local task = require("@std/task")

export type Models = { heavy: string, medium: string, light: string }
export type Efforts = { heavy: string?, medium: string?, light: string? }
export type NativeHarness = { engine: string, models: Models, efforts: Efforts?, native: true }
export type Harness = {
	engine: string,
	command: string?,
	models: Models,
	efforts: Efforts?,
	args: (string, string, string, string?) -> { string },
	reportOnStdout: boolean,
	promptFlag: string?,
	exhaustedUntil: (string, number) -> number?,
}
type Exhaustion = { marker: string, untilTime: number, previous: number, lastExhausted: number, recovered: boolean }
export type Memory = { availableBytes: number, swapFraction: number, hold: string? }
export type Policy = {
	stateDir: string,
	defaultMode: string?,
	resource: string,
	resourceKeys: ((body: string) -> { string })?,
	slots: () -> number,
	memory: { minimumBytes: number, maximumSwap: number, units: ((body: string) -> number)? }?,
	lightSlots: (() -> number)?,
	helperSlots: ((stateDirectory: string) -> number?)?,
	reportedIdleSeconds: number?,
	reportedIdleChildren: { string }?,
	landingPause: LandingPause?,
	pruneContinuations: ("landed" | "missing")?,
	unreadSeconds: number?,
	unresolvedSeconds: number?,
	landingFirst: boolean?,
	startInterval: number?,
	releaseDir: string?,
	caps: Caps,
	main: string,
	branchPrefix: string,
	extraManagedRoots: { string }?,
	legacyHarness: string?,
	worktreeCommand: (({ string }) -> { string })?,
	objectives: string?,
	grace: number?,
	owners: { roots: { string }, orphanAge: number, markers: string?, nativeClaims: boolean? }?,
	premise: { behind: number }?,
	stall: { waiting: number?, resource: number? }?,
	checkBrief: ((body: string, repo: string) -> string?)?,
	prompt: { skill: string, never: string, neverAddition: string?, headers: { string }? }?,
	setup: { string }?,
	restack: { note: string }?,
	maxBatch: number?,
	maxWaitingLandings: number?,
	relane: { landing: string, hold: string }?,
}
export type LandingPause = { keep: number, spare: { string }? }
export type Caps = { minimum: number, maximum: number, open: number? }
export type Idle = { id: string, message: string }
export type ResourceProcess = { pid: number, age: number, path: string? }
local Queue = {}

local function span(seconds: number): string
	return if seconds % 3600 == 0 then ("%dh"):format(seconds // 3600) else ("%dm"):format(seconds // 60)
end

function Queue.model(models: Models, tier: string): string
	if tier == "light" then
		return models.light
	end
	return if tier == "medium" then models.medium else models.heavy
end

function Queue.effort(efforts: Efforts?, tier: string, chosen: string?): string?
	if chosen then
		return chosen
	end
	if not efforts then
		return nil
	end
	if tier == "light" then
		return efforts.light
	end
	return if tier == "medium" then efforts.medium else efforts.heavy
end

function Queue.secondaries(deps: { secondary: Harness?, secondaries: { Harness }? }): { Harness }
	assert(deps.secondary == nil or deps.secondaries == nil, "give either secondary or secondaries, not both")
	return deps.secondaries or (if deps.secondary then { deps.secondary } else {})
end

function Queue.capRule(caps: Caps): string
	return ("use one cap: <minutes>m or <hours>h between %s and %s%s"):format(
		span(caps.minimum),
		span(caps.maximum),
		if caps.open then ", or cap: none" else ""
	)
end

function Queue.capSeconds(caps: Caps, limit: string): number?
	if limit == "none" then
		return caps.open
	end
	local amount, unit = limit:match("^(%d+)([mh])$")
	local seconds = if amount then assert(tonumber(amount)) * (if unit == "h" then 3600 else 60) else nil
	return if seconds and seconds >= caps.minimum and seconds <= caps.maximum then seconds else nil
end
type Brief = {
	name: string,
	brief: string,
	resource: boolean,
	cap: number,
	objective: string?,
	rank: number?,
	model: string,
	effort: string?,
}
export type Status = "running" | "reported" | "exited without a report" | "over the cap"
export type Observation = { startedAt: number, reported: boolean, alive: boolean }
type Run = {
	lane: { name: string, startedAt: number, report: string, pid: number?, status: Status },
	resource: boolean,
	cap: number,
	identity: string?,
	engine: string,
	exhaustedUntil: number?,
	legacy: boolean?,
	requested: boolean?,
}

export type Deps = {
	load: Load.Probe?,
	releaseRunning: (() -> boolean)?,
	bootTime: (() -> number?)?,
	land: LandQueue.Land,
	now: () -> number,
	hygiene: (Hygiene.Config, (string) -> boolean, (string) -> ()) -> (),
	identity: (number) -> string?,
	cpuTime: ((number) -> string?)?,
	tree: ((number) -> { LaneProcess.Entry })?,
	idle: (() -> { Idle })?,
	helpers: (trees: string) -> { [string]: boolean },
	primary: NativeHarness,
	secondary: Harness?,
	secondaries: { Harness }?,
	executable: (string) -> string?,
	run: ({ string }, string) -> string,
	print: (string) -> (),
	memory: (() -> Memory?)?,
	resources: (() -> { ResourceProcess })?,
	resourceInventory: (() -> ({ [string]: boolean }, { [string]: string }))?,
	withExternalClose: ((ResourceProcess, () -> string?) -> string?)?,
	realpath: ((string) -> string?)?,
	signal: ((number, string) -> boolean)?,
	wait: ((number) -> ())?,
	created: ((string) -> number?)?,
	modified: ((string) -> number?)?,
	behind: ((repo: string, revision: string, trunk: string) -> number?)?,
	ahead: ((repo: string, branch: string, trunk: string) -> number?)?,
	revision: ((repo: string, ref: string) -> string?)?,
	stacked: ((repo: string, branch: string, trunk: string, prefix: string) -> { string })?,
	branchCreated: ((repo: string, branch: string) -> number?)?,
}

function Queue.classify(lane: Observation, now: number, capSeconds: number): Status
	assert(capSeconds > 0 and capSeconds < math.huge, "expected a positive time cap in seconds")
	if lane.reported then
		return "reported"
	elseif not lane.alive then
		return "exited without a report"
	elseif now - lane.startedAt >= capSeconds then
		return "over the cap"
	end
	return "running"
end

local function premise(policy: Policy, repo: string, body: string, started: boolean, deps: Deps): string?
	local rule = policy.premise
	if not rule then
		return nil
	end
	local revision: string? = nil
	for line in body:gmatch("[^\r\n]+") do
		if line:match("^verified:") then
			local named = line:match("^verified: *(%x+) *$")
			if revision or not named or #named < 7 then
				return "use one verified: <commit>"
			end
			revision = named
		end
	end
	if not revision then
		return "name the commit the brief was checked against with verified: <commit>"
	end
	local distance = assert(deps.behind, "supply a behind function for the premise rule")(repo, revision, policy.main)
	if not distance then
		return ("verified commit %s is not on %s"):format(revision, policy.main)
	elseif not started and distance > rule.behind then
		return ("verified commit %s is %d commits behind %s; check the brief again"):format(
			revision,
			distance,
			policy.main
		)
	end
	return nil
end

local MODEL_RULE = "use one model: heavy, model: medium or model: light"

local function parseBrief(
	policy: Policy,
	name: string,
	path: string,
	anchors: () -> { [string]: boolean },
	repo: string,
	deps: Deps,
	started: boolean?
): (Brief?, string?)
	if not name:match("^[%w][%w_%.%-]*$") then
		return nil, "invalid lane name"
	end
	local read, bytes = pcall(fs.readFileToString, path)
	if not read then
		return nil, tostring(bytes)
	end
	local body = bytes:gsub("\r\n", "\n")
	local resource, rest = body:match("^" .. policy.resource .. ": *([a-z]+) *\n(.*)$")
	if (resource ~= "yes" and resource ~= "no") or not rest then
		return nil, "first line must be " .. policy.resource .. ": yes|no"
	end
	local cap: number? = nil
	local objective: string? = nil
	local rank: number? = nil
	local weight: string? = nil
	local effort: string? = nil
	local assignment = false
	for line in rest:gmatch("[^\n]+") do
		local limit = line:match("^cap: *(.-) *$")
		local anchor = if policy.objectives then line:match("^objective: *(.-) *$") else nil
		local position = line:match("^rank: *(%d+) *$")
		local model = line:match("^model: *(.-) *$")
		local level = line:match("^effort: *(.-) *$")
		if model then
			if weight or (model ~= "heavy" and model ~= "medium" and model ~= "light") then
				return nil, MODEL_RULE
			end
			weight = model
		elseif level then
			if effort or not level:match("^[%w_%-]+$") then
				return nil, "use one effort: <level> naming a reasoning effort the harness accepts"
			end
			effort = level
		elseif position then
			if rank or tonumber(position) == 0 then
				return nil, "use one rank: <positive number>"
			end
			rank = tonumber(position)
		elseif anchor then
			if objective or not anchors()[anchor] then
				return nil, "use one objective: <anchor> naming an anchor in " .. assert(policy.objectives)
			end
			objective = anchor
		elseif limit then
			local seconds = Queue.capSeconds(policy.caps, limit)
			if cap or not seconds then
				return nil, Queue.capRule(policy.caps)
			end
			cap = seconds
		elseif line:find("%S") and not (policy.premise and line:match("^verified:")) then
			assignment = true
		end
	end
	if not weight then
		return nil, MODEL_RULE
	end
	if not cap or not assignment then
		return nil, "supply a time cap and a helper assignment"
	end
	local problem = premise(policy, repo, rest, started == true, deps)
	if problem then
		return nil, problem
	end
	local refused = if policy.checkBrief then policy.checkBrief(body, repo) else nil
	if refused then
		return nil, refused
	end
	return {
		name = name,
		brief = path,
		resource = resource == "yes",
		cap = cap,
		objective = objective,
		rank = rank,
		model = weight,
		effort = effort,
	},
		nil
end

local function briefs(
	policy: Policy,
	directory: string,
	known: { [string]: boolean },
	anchors: () -> { [string]: boolean },
	repo: string,
	deps: Deps
): ({ Brief }, { string })
	local pending: { Brief } = {}
	local invalid: { string } = {}
	if fs.exists(directory) then
		for _, entry in fs.listDirectory(directory) do
			local name = entry.name:match("^(.*)%.txt$")
			if not name or entry.type ~= "file" or known[name] ~= nil then
				continue
			end
			local path = directory .. "/" .. entry.name
			local brief, reason = parseBrief(policy, name, path, anchors, repo, deps)
			if brief then
				table.insert(pending, brief)
			else
				local filename = entry.name:gsub("%c", function(char)
					return ("\\x%02x"):format(string.byte(char))
				end)
				table.insert(invalid, "INVALID " .. filename .. ": " .. assert(reason))
			end
		end
	end
	table.sort(invalid)
	return pending, invalid
end

local function readRuns(root: string, legacy: string): { Run }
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

local function laneOf(path: string, roots: { string }): (string?, string?)
	for _, root in roots do
		local name = path:sub(1, #root + 1) == root .. "/" and path:sub(#root + 2):match("^([^/]+)/")
		if name then
			return root .. "/" .. name, name
		end
	end
	return nil, nil
end

type Closing = { pid: number, identity: string? }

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

local function ownerRoots(policy: Policy, trees: string): { string }
	local roots = { trees }
	if policy.owners then
		table.move(policy.owners.roots, 1, #policy.owners.roots, 2, roots)
	end
	return roots
end

local function markerDirectory(policy: Policy, root: string): string?
	return if policy.owners and policy.owners.markers then root .. "/" .. policy.owners.markers else nil
end

local function marked(markers: string?, name: string): boolean
	return markers ~= nil and fs.exists(markers .. "/" .. name .. ".txt")
end

local function closeOrphans(
	policy: Policy,
	trees: string,
	live: (string) -> boolean,
	deps: Deps,
	inspectOnly: boolean?
): { [string]: number }
	local holding: { [string]: number } = {}
	local owners = policy.owners
	if not owners or not deps.resources then
		return holding
	end
	local roots = ownerRoots(policy, trees)
	local signal = assert(deps.signal, "supply a signal function to close orphaned resources")
	local closing: { Closing } = {}
	for _, item in deps.resources() do
		local tree, name = laneOf(item.path or "", roots)
		if not tree or not name then
			continue
		end
		local present = fs.exists(tree)
		if present and live(name) then
			holding[name] = (holding[name] or 0) + 1
		elseif not inspectOnly and item.age >= owners.orphanAge then
			local identity = deps.identity(item.pid)
			if signal(item.pid, "TERM") then
				table.insert(closing, { pid = item.pid, identity = identity })
				deps.print(
					("CLOSED %s PID %d unsaved after %ds: %s (%s)"):format(
						policy.resource,
						item.pid,
						item.age,
						assert(item.path),
						if present then "lane is not live" else "worktree is gone"
					)
				)
			end
		end
	end
	terminate(closing, deps)
	return holding
end

local PREMISE = "Add a verified: <commit> line naming the trunk commit the follow-up was checked against.\n"

local function launch(
	policy: Policy,
	repo: string,
	trees: string,
	root: string,
	brief: Brief,
	harness: Harness,
	executable: string,
	deadline: number?,
	deps: Deps
): Run
	local name = brief.name
	local tree = trees .. "/" .. name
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
		local add = { "git", "worktree", "add", "-b", policy.branchPrefix .. name, "--", tree, policy.main }
		deps.run(if policy.worktreeCommand then policy.worktreeCommand(add) else add, repo)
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
		Queue.model(harness.models, brief.model),
		Queue.effort(harness.efforts, brief.model, brief.effort)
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

local function reapReported(policy: Policy, root: string, run: Run, limit: number, deps: Deps)
	local pid, identity = run.lane.pid, run.identity
	if not pid or not identity or not deps.signal or not (deps.cpuTime or deps.tree) then
		return
	end
	local file = root .. "/reports/" .. run.lane.name .. ".cpu"
	local cpu, entries = idleSample(policy, pid, deps)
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

local function pruneContinuations(policy: Policy, trees: string, root: string, runs: { Run }, deps: Deps)
	local rule = policy.pruneContinuations
	if not rule or not fs.exists(trees) then
		return
	end
	local latest: { [string]: Run } = {}
	for _, run in runs do
		latest[run.lane.name] = run
	end
	local settled = LandQueue.enqueuedOrLanded(root .. "/land-queue")
	local notices: { string } = {}
	for name, run in latest do
		local pid = run.lane.pid
		if
			not run.requested
			or fs.exists(trees .. "/" .. name)
			or (pid and run.identity and deps.identity(pid) == run.identity)
		then
			continue
		end
		local reason: string? = nil
		local successor = name
		for _ = 0, 8 do
			if settled[successor] == "landed" then
				reason = (if successor == name then "it" else successor) .. " landed"
				break
			end
			successor = Queue.relaneName(successor)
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

type Pause = { lane: string, pid: number, identity: string }

local function readPauses(root: string): { Pause }
	local pauses: { Pause } = {}
	for line in (Files.readFile(root .. "/landing-pauses") or ""):gmatch("[^\n]+") do
		local lane, pid, identity = line:match("^([^\t]+)\t(%d+)\t(.+)$")
		assert(lane and pid and identity, "invalid landing pause: " .. line)
		table.insert(pauses, { lane = lane, pid = LaneProcess.parsePid(pid), identity = identity })
	end
	return pauses
end

local function savePauses(root: string, pauses: { Pause })
	local file = root .. "/landing-pauses"
	local lines: { string } = {}
	for _, pause in pauses do
		table.insert(lines, ("%s\t%d\t%s\n"):format(pause.lane, pause.pid, pause.identity))
	end
	if #lines > 0 then
		Files.writeFile(file, table.concat(lines))
	elseif fs.exists(file) then
		fs.remove(file)
	end
end

local function yielding(
	policy: Policy,
	root: string,
	rule: LandingPause,
	deps: Deps
): { { lane: string, entry: LaneProcess.Entry } }
	local tree = assert(deps.tree, "supply a tree function to pause helpers during a landing")
	local runs = readRuns(root, policy.legacyHarness or deps.primary.engine)
	local latest: { [string]: Run } = {}
	for _, run in runs do
		latest[run.lane.name] = run
	end
	local found: { { lane: string, entry: LaneProcess.Entry } } = {}
	local working = 0
	for _, run in runs do
		local pid, report = run.lane.pid, run.lane.report
		if
			latest[run.lane.name] ~= run
			or not pid
			or not run.identity
			or (LaneProcess.reported(report) and fs.metadata(report).size > 0)
			or deps.identity(pid) ~= run.identity
		then
			continue
		end
		working += 1
		if working <= rule.keep then
			continue
		end
		local spared: { [number]: boolean } = {}
		local entries = tree(pid)
		for _, entry in entries do
			if entry.pid == process.pid() then
				entries = {}
				break
			end
		end
		for _, entry in entries do
			if
				spared[entry.parent]
				or (entry.pid ~= pid and rule.spare ~= nil and Scoped.matches(entry.command, rule.spare))
			then
				spared[entry.pid] = true
			else
				table.insert(found, { lane = run.lane.name, entry = entry })
			end
		end
	end
	return found
end

local function yieldToLanding(policy: Policy, root: string, deps: Deps)
	local rule = policy.landingPause
	local held = readPauses(root)
	if not rule and #held == 0 then
		return
	end
	local signal = assert(deps.signal, "supply a signal function to pause helpers during a landing")
	local sample = if deps.load then deps.load() else nil
	local landing = LandQueue.inspect(root .. "/land-queue", deps.identity).alive
	local wanted = if rule and landing and Load.high(sample) then yielding(policy, root, rule, deps) else {}
	local wants: { [number]: boolean } = {}
	for _, item in wanted do
		wants[item.entry.pid] = true
	end
	local kept: { Pause } = {}
	local owned: { [number]: boolean } = {}
	local resumed: { [string]: boolean } = {}
	for index = #held, 1, -1 do
		local pause = held[index]
		if deps.identity(pause.pid) ~= pause.identity then
			continue
		elseif wants[pause.pid] or not signal(pause.pid, "CONT") then
			table.insert(kept, 1, pause)
			owned[pause.pid] = true
			if not wants[pause.pid] then
				deps.print(("HELD %s: could not resume PID %d; the next tick retries"):format(pause.lane, pause.pid))
			end
		else
			resumed[pause.lane] = true
		end
	end
	local stopping: { Pause } = {}
	local paused: { [string]: number } = {}
	for _, item in wanted do
		local pid = item.entry.pid
		if item.entry.stopped then
			continue
		end
		local identity = deps.identity(pid)
		if identity then
			local pause: Pause = { lane = item.lane, pid = pid, identity = identity }
			table.insert(stopping, pause)
			if not owned[pid] then
				table.insert(kept, pause)
			end
		end
	end
	savePauses(root, kept)
	for _, pause in stopping do
		if deps.identity(pause.pid) == pause.identity and signal(pause.pid, "STOP") then
			paused[pause.lane] = (paused[pause.lane] or 0) + 1
		end
	end
	local lines: { string } = {}
	for lane, count in paused do
		table.insert(
			lines,
			("PAUSED %s: landing running, %s; %d processes stopped"):format(lane, Load.describe(sample), count)
		)
	end
	for lane in resumed do
		if not paused[lane] then
			table.insert(
				lines,
				("RESUMED %s: %s"):format(
					lane,
					if landing and rule then Load.describe(sample) else "no landing is running"
				)
			)
		end
	end
	table.sort(lines)
	for _, line in lines do
		deps.print(line)
	end
end

local function resumeClaims(
	policy: Policy,
	repo: string,
	trees: string,
	root: string,
	runs: { Run },
	anchors: () -> { [string]: boolean },
	deps: Deps
)
	local markers = markerDirectory(policy, root)
	local boot = if deps.bootTime then deps.bootTime() else nil
	local modified = deps.modified
	if not policy.owners or not policy.owners.nativeClaims or not markers or not boot or not modified then
		return
	end
	if not fs.exists(markers) then
		return
	end
	local held = LandQueue.held(root .. "/land-queue")
	local live: { [string]: boolean }? = nil
	for _, entry in fs.listDirectory(markers) do
		local name = entry.name:match("^([%w][%w_%.%-]*)%.txt$")
		local marker = markers .. "/" .. entry.name
		local claimed = if name and entry.type == "file" then modified(marker) else nil
		if not name or not claimed or claimed >= boot then
			continue
		end
		local report = root .. "/reports/" .. name .. ".txt"
		local brief = root .. "/queue/" .. name .. ".txt"
		if fs.exists(brief) or fs.exists(report) or held[name] ~= nil or not fs.exists(trees .. "/" .. name) then
			continue
		end
		local running = false
		for _, run in runs do
			local pid = run.lane.pid
			if run.lane.name == name and pid and run.identity and deps.identity(pid) == run.identity then
				running = true
			end
		end
		live = live or deps.helpers(trees)
		if running or assert(live)[name] ~= nil then
			continue
		end
		local parsed, problem = parseBrief(policy, name, marker, anchors, repo, deps, true)
		if not parsed then
			deps.print(
				("HELD %s: claimed before the host restarted, but its brief cannot resume: %s"):format(
					name,
					tostring(problem)
				)
			)
			continue
		end
		fs.move(marker, brief)
		local resumed: Run = {
			lane = { name = name, startedAt = deps.now(), report = report, status = "exited without a report" },
			resource = parsed.resource,
			cap = parsed.cap,
			engine = deps.primary.engine,
			requested = true,
		}
		table.insert(runs, resumed)
		saveRuns(root, runs)
		deps.print(
			("RESUMING %s: claimed before the host restarted and has no live worker or report; continuing in place with its %s cap"):format(
				name,
				span(parsed.cap)
			)
		)
	end
end

local function slotHolders(active: { [string]: boolean }): string
	local names = {}
	for name, holds in active do
		if holds then
			table.insert(names, name)
		end
	end
	table.sort(names)
	return if #names == 0 then "requested slots exceed pool capacity" else "slots held by " .. table.concat(names, ", ")
end

function Queue.dispatchMode(root: string, default: string?): string
	local mode = (Files.readFile(root .. "/dispatch-mode") or default or "delegated"):match("^%s*(%a+)%s*$")
	assert(
		mode == "solo" or mode == "hands" or mode == "delegated",
		"invalid dispatch-mode: set mode solo, hands or delegated"
	)
	return mode
end

local function urgent(file: string): boolean
	local body = "\n" .. fs.readFileToString(file):lower() .. "\n"
	return body:find("\n[ \t]*production fix:[ \t]*%S") ~= nil or body:find("\nblocks:[ \t]*ship[ \t\r]*\n") ~= nil
end

local function blockers(policy: Policy, root: string, deps: Deps): { string }
	local now = deps.now()
	local store = Reports.store(root)
	local unread, stale = policy.unreadSeconds or 900, policy.unresolvedSeconds or 14400
	local resolved = LandQueue.enqueuedOrLanded(root .. "/land-queue")
	local lines = {}
	for _, name in store.names() do
		if resolved[name] == "landed" then
			continue
		end
		local file = root .. "/reports/" .. name .. ".txt"
		local modified = if deps.modified then deps.modified(file) else fs.metadata(file).modified:toSeconds()
		local age = if modified then now - modified else 0
		if age <= math.min(unread, stale) then
			continue
		end
		local body = store.report(name)
		if body and body ~= "" then
			if age > unread and store.marker(name) ~= store.digest(body) then
				table.insert(lines, name .. "\tunread report: lanes read " .. name)
			elseif age > stale and not resolved[name] then
				table.insert(lines, name .. "\treported: enqueue or continue " .. name)
			end
		end
	end
	table.sort(lines)
	return lines
end

local function releaseDir(policy: Policy, repo: string): string
	return repo .. "/" .. (policy.releaseDir or policy.stateDir .. "/release")
end

local function pressure(policy: Policy, repo: string, root: string, deps: Deps): string?
	if policy.landingFirst == false or not deps.load then
		return nil
	end
	local release = if deps.releaseRunning
		then deps.releaseRunning()
		else fs.exists(releaseDir(policy, repo) .. "/running")
	if release or LandQueue.inspect(root .. "/land-queue", deps.identity).alive then
		local sample = deps.load()
		if Load.high(sample) then
			return (if release then "release" else "landing") .. " running, " .. Load.describe(sample)
		end
	end
	return nil
end

local function cycle(
	policy: Policy,
	repo: string,
	trees: string,
	root: string,
	action: string,
	deps: Deps,
	claim: string?
)
	local tick = action == "tick"
	local mode = Queue.dispatchMode(root, policy.defaultMode)
	local solo = mode == "solo" or mode == "hands"
	local runs = readRuns(root, policy.legacyHarness or deps.primary.engine)
	local backlog: { [string]: boolean }? = nil
	local function anchors(): { [string]: boolean }
		backlog = backlog or Objectives.anchors(Files.readFile(repo .. "/" .. assert(policy.objectives)) or "")
		return assert(backlog)
	end
	if tick then
		resumeClaims(policy, repo, trees, root, runs, anchors, deps)
		pruneContinuations(policy, trees, root, runs, deps)
	end
	local latest: { [string]: Run } = {}
	local deadlines: { [string]: number } = {}
	for _, run in runs do
		local name = run.lane.name
		if latest[name] and latest[name].requested then
			deadlines[name] = nil
		end
		latest[name] = run
		deadlines[name] = deadlines[name] or run.lane.startedAt + run.cap
	end
	local known: { [string]: boolean } = {}
	local resource: { [string]: boolean } = {}
	local light: { [string]: boolean } = {}
	local resumes: { [string]: Brief } = {}
	local secondaries = Queue.secondaries(deps)
	local byEngine: { [string]: Harness } = {}
	local exhausted: { [string]: Exhaustion } = {}
	for _, harness in secondaries do
		local marker = root .. "/" .. harness.engine .. "-exhausted-until"
		local untilTime = assert(tonumber(Files.readFile(marker) or "0"))
		byEngine[harness.engine] = harness
		exhausted[harness.engine] =
			{ marker = marker, untilTime = untilTime, previous = untilTime, lastExhausted = 0, recovered = false }
	end
	for _, run in runs do
		local entry = exhausted[run.engine]
		if entry and run.exhaustedUntil then
			entry.lastExhausted = math.max(entry.lastExhausted, run.lane.startedAt)
		end
	end
	local deaths: { [string]: number } = {}
	for _, run in runs do
		if run.requested then
			deaths[run.lane.name] = nil
		elseif run.lane.status == "exited without a report" then
			deaths[run.lane.name] = (deaths[run.lane.name] or 0) + 1
		end
	end
	local now = deps.now()
	local boot = if deps.bootTime then deps.bootTime() else nil
	local listing: { string } = {}
	local changed = false
	for _, run in runs do
		local lane = run.lane
		if latest[lane.name] ~= run then
			continue
		end
		local alive = lane.pid ~= nil and run.identity ~= nil and deps.identity(lane.pid) == run.identity
		local cli = byEngine[run.engine]
		local lastMessage = if cli and cli.engine == "codex" then Reports.lastMessagePath(lane.report) else nil
		local hasReport = (not alive or (cli ~= nil and not cli.reportOnStdout))
			and LaneProcess.reported(lane.report)
			and fs.metadata(lane.report).size > 0
		local incomplete = lastMessage ~= nil
			and hasReport
			and Reports.summaryProblem(Files.readFile(lane.report)) ~= nil
		local status = Queue.classify({
			startedAt = deadlines[lane.name] - run.cap,
			alive = alive,
			reported = hasReport and not incomplete,
		}, now, run.cap)
		if tick and alive and lane.pid and status == "reported" and policy.reportedIdleSeconds then
			reapReported(policy, root, run, policy.reportedIdleSeconds, deps)
			alive = deps.identity(lane.pid) == run.identity
		end
		if
			tick
			and not alive
			and fs.exists(root .. "/queue/" .. lane.name .. ".txt")
			and not fs.exists(trees .. "/" .. lane.name)
		then
			local reason = if status == "reported" then "a report" else "a previous run"
			deps.print(
				"HELD "
					.. lane.name
					.. ": queued brief has "
					.. reason
					.. " but no worktree; review the lane and queue a fresh lane name"
			)
		end
		if not alive and (lane.pid ~= nil or run.legacy) then
			if cli and status == "exited without a report" then
				run.exhaustedUntil = exhaustion(root .. "/reports/" .. lane.name .. ".log", cli, now)
				if run.exhaustedUntil then
					local entry = exhausted[cli.engine]
					entry.untilTime = math.max(entry.untilTime, run.exhaustedUntil)
				end
			end
			lane.pid = nil
			changed = true
		end
		if cli and status == "reported" and lane.startedAt > exhausted[cli.engine].lastExhausted then
			exhausted[cli.engine].recovered = true
		end
		local lastMessageSaved = false
		local displayStatus: string = status
		local paths = lane.report
		if lastMessage and status == "exited without a report" then
			lastMessageSaved = LaneProcess.reported(lastMessage)
			paths ..= "\tlast message: " .. lastMessage .. (if lastMessageSaved then "" else " (missing)")
			if incomplete then
				displayStatus = "exited with a report missing a summary block"
			end
		end
		if lane.status ~= status then
			lane.status = status
			changed = true
			if tick then
				deps.print(lane.name .. "\t" .. displayStatus .. "\t" .. paths)
			end
		end
		known[lane.name] = alive
		if alive then
			if run.resource then
				resource[lane.name] = true
			else
				light[lane.name] = true
			end
		end
		local retry = status == "exited without a report"
			and not incomplete
			and not lastMessageSaved
			and (
				run.exhaustedUntil ~= nil
				or (boot ~= nil and lane.startedAt < boot)
				or (deaths[lane.name] or 0) < 1
					and startupDeath(root .. "/reports/" .. lane.name .. ".log", lane.startedAt)
			)
		if (run.requested and not alive and not fs.exists(lane.report)) or (retry and now < deadlines[lane.name]) then
			local brief = root .. "/queue/" .. lane.name .. ".txt"
			if fs.exists(brief) and fs.exists(trees .. "/" .. lane.name) then
				local parsed = parseBrief(policy, lane.name, brief, anchors, repo, deps, true)
				resumes[lane.name] = {
					name = lane.name,
					brief = brief,
					resource = run.resource,
					cap = run.cap,
					objective = if parsed then parsed.objective else nil,
					model = if parsed then parsed.model else "heavy",
					rank = if parsed then parsed.rank else nil,
					effort = if parsed then parsed.effort else nil,
				}
			end
		end
		table.insert(
			listing,
			lane.name .. "\t" .. (if run.requested then "continuation queued" else displayStatus) .. "\t" .. paths
		)
	end
	for _, harness in secondaries do
		local entry = exhausted[harness.engine]
		if entry.recovered and entry.untilTime == entry.previous and entry.untilTime > now then
			entry.untilTime = 0
		end
		if tick and entry.untilTime ~= entry.previous then
			Files.writeFile(entry.marker, tostring(entry.untilTime) .. "\n")
		end
	end
	if tick and changed then
		saveRuns(root, runs)
	end
	local live: { [string]: boolean }? = nil
	local function helpers(): { [string]: boolean }
		live = live or deps.helpers(trees)
		return assert(live)
	end
	if action ~= "status" and not claim then
		local held = LandQueue.held(root .. "/land-queue")
		deps.hygiene({
			repo = repo,
			trunk = policy.main,
			lanesRoot = trees,
			lanePath = function(branch: string): string?
				local name = if branch:sub(1, #policy.branchPrefix) == policy.branchPrefix
					then branch:sub(#policy.branchPrefix + 1):match("^([^/]+)$")
					else nil
				return if name then trees .. "/" .. name else nil
			end,
			extraManagedRoots = policy.extraManagedRoots,
			dryRun = not tick,
		}, function(name)
			if known[name] == true or resumes[name] ~= nil or held[name] == true then
				return true
			elseif not name:find("/", 1, true) and fs.exists(root .. "/queue/" .. name .. ".txt") then
				deps.print("HELD " .. name .. ": brief remains in queue")
				return true
			elseif not policy.grace or name:find("/", 1, true) then
				return false
			elseif helpers()[name] ~= nil then
				return true
			end
			local created = if deps.created then deps.created(trees .. "/" .. name) else nil
			return created ~= nil and now - created < assert(policy.grace)
		end, deps.print)
		if not tick then
			return
		end
		if policy.objectives then
			Objectives.promote(root .. "/next", root .. "/queue", function(name)
				return held[name] ~= nil
			end, function(name)
				return known[name] ~= nil or fs.exists(trees .. "/" .. name)
			end, deps.print)
		end
	end
	local doing = markerDirectory(policy, root)
	if policy.owners and policy.owners.nativeClaims and doing and fs.exists(doing) then
		for _, entry in fs.listDirectory(doing) do
			local name = entry.name:match("^(.+)%.txt$")
			if entry.type == "file" and name and known[name] ~= true then
				local body = fs.readFileToString(doing .. "/" .. entry.name)
				local heavy = body:match("^" .. policy.resource .. ":%s*yes%s") ~= nil
				known[name] = true
				if heavy then
					resource[name] = true
				else
					light[name] = true
				end
				table.insert(listing, name .. "\trunning natively\t" .. doing .. "/" .. entry.name)
			end
		end
	end
	local queued, invalid = briefs(policy, root .. "/queue", known, anchors, repo, deps)
	local pending: { Brief } = {}
	local continuing: { [string]: boolean } = {}
	for _, brief in queued do
		local name = brief.name
		local tree = trees .. "/" .. name
		local report = root .. "/reports/" .. name .. ".txt"
		local reason: string? = nil
		if fs.exists(report) and (not fs.exists(tree) or fs.metadata(report).size > 0) then
			reason = "queued brief already has a report; review the lane and queue a fresh lane name"
		elseif fs.exists(tree) then
			local commits = if deps.ahead then deps.ahead(repo, policy.branchPrefix .. name, policy.main) else nil
			if commits and commits > 0 then
				continuing[name] = true
			else
				reason =
					"worktree already exists with no lane commits; review it, then remove it or queue a fresh lane name"
			end
		end
		if not reason then
			table.insert(pending, brief)
		elseif tick or claim then
			deps.print("HELD " .. name .. ": " .. reason)
		else
			table.insert(listing, name .. "\theld\t" .. brief.brief)
		end
	end
	if policy.premise and doing and fs.exists(doing) then
		for _, entry in fs.listDirectory(doing) do
			if entry.type == "file" and entry.name:match("%.txt$") then
				local problem = premise(policy, repo, fs.readFileToString(doing .. "/" .. entry.name), true, deps)
				if problem then
					table.insert(
						invalid,
						("INVALID %s/%s: %s"):format(doing:match("[^/]+$") or "", entry.name, problem)
					)
				end
			end
		end
		table.sort(invalid)
	end
	for _, brief in resumes do
		table.insert(pending, brief)
	end
	table.sort(pending, function(a: Brief, b: Brief)
		local left, right = a.rank or math.huge, b.rank or math.huge
		if left ~= right then
			return left < right
		end
		local first = resumes[a.name] ~= nil or continuing[a.name] == true
		if first ~= (resumes[b.name] ~= nil or continuing[b.name] == true) then
			return first
		end
		return a.name < b.name
	end)
	if tick then
		local path = root .. "/invalid.txt"
		local previous = Files.readFile(path) or ""
		local current = table.concat(invalid, "\n")
		if current ~= previous then
			local seen: { [string]: boolean } = {}
			for line in previous:gmatch("[^\n]+") do
				seen[line] = true
			end
			for _, line in invalid do
				if not seen[line] then
					deps.print(line)
				end
			end
			Files.writeFile(path, current)
		end
	else
		table.move(invalid, 1, #invalid, #listing + 1, listing)
	end
	local unfinished = blockers(policy, root, deps)
	if not tick and not claim then
		for _, line in unfinished do
			deps.print("BLOCKED " .. line)
		end
		for _, line in LandQueue.recent(root .. "/land-queue") do
			deps.print(line)
		end
	end
	for _, brief in pending do
		if continuing[brief.name] then
			table.insert(listing, brief.name .. "\tcontinuation queued\t" .. brief.brief)
		elseif not resumes[brief.name] then
			table.insert(listing, brief.name .. "\tqueued\t" .. brief.brief)
		end
	end
	local secondary: Harness? = nil
	local binary: string? = nil
	local unavailable: { string } = {}
	for _, harness in secondaries do
		local untilTime = exhausted[harness.engine].untilTime
		if now < untilTime then
			table.insert(unavailable, harness.engine .. " exhausted until " .. os.date("%Y-%m-%d %H:%M", untilTime))
		else
			local found = deps.executable(harness.command or harness.engine)
			if found then
				secondary, binary = harness, found
				break
			end
			table.insert(unavailable, harness.engine .. " is not installed")
		end
	end
	local reason: string? = if binary
		then nil
		elseif #secondaries == 0 then "no secondary harness"
		else table.concat(unavailable, "; ")
	if not tick and not claim then
		if solo then
			table.insert(listing, "SOLO: claim eligible briefs directly")
		elseif reason and #pending > 0 then
			table.insert(listing, waitingLine(deps.primary, reason, {}))
		end
		local paused: { [string]: number } = {}
		for _, pause in readPauses(root) do
			paused[pause.lane] = (paused[pause.lane] or 0) + 1
		end
		for name, count in paused do
			table.insert(listing, ("%s\tpaused for a landing\t%d stopped"):format(name, count))
		end
		if fs.exists(root .. "/next") then
			for _, entry in fs.listDirectory(root .. "/next") do
				local lane = entry.name:match("^(.*)%.txt$")
				if lane and entry.type == "file" then
					table.insert(listing, lane .. "\tfollow-up\t" .. root .. "/next/" .. entry.name)
				end
			end
		end
		table.sort(listing)
		for _, line in listing do
			deps.print(line)
		end
		return
	end
	if #pending > 0 then
		local workers = table.clone(helpers())
		for _, brief in pending do
			if workers[brief.name] then
				workers[brief.name] = brief.resource
			end
		end
		for name, needsResource in workers do
			if known[name] ~= true then
				known[name] = true
				resource[name] = needsResource
				light[name] = not needsResource
			end
		end
	end
	local markers = markerDirectory(policy, root)
	local holding = closeOrphans(policy, trees, function(name)
		return known[name] == true or helpers()[name] ~= nil or marked(markers, name)
	end, deps, claim ~= nil)
	for name in holding do
		resource[name] = true
	end
	local selected: { [string]: boolean } = {}
	local helperSlots = if not solo and policy.helperSlots then policy.helperSlots(root) else nil
	assert(
		not helperSlots or (helperSlots >= 0 and helperSlots % 1 == 0),
		"expected a nonnegative whole number of helper slots"
	)
	local rule = policy.landingPause
	local yields = rule ~= nil and not solo and LandQueue.inspect(root .. "/land-queue", deps.identity).alive
	local helperLimit = math.min(helperSlots or math.huge, if rule and yields then rule.keep else math.huge)
	local helpersRemaining = helperLimit
	for _, active in known do
		if active then
			helpersRemaining -= 1
		end
	end
	local function holdForHelpers(name: string): boolean
		if helpersRemaining > 0 then
			return false
		end
		deps.print(
			("HELD %s: total helper cap (%d) reached%s"):format(
				name,
				helperLimit,
				if helperLimit == helperSlots then "" else " while a landing runs"
			)
		)
		return true
	end
	local slots = policy.slots()
	local reserved = 0
	local memory = policy.memory
	local open: { [string]: boolean } = {}
	local owners: { [string]: string } = {}
	if deps.resourceInventory then
		open, owners = deps.resourceInventory()
		owners = table.clone(owners)
	end
	local function demand(file: string): (number, number, { string })
		local body = Files.readFile(file) or ""
		local keys = if policy.resourceKeys then policy.resourceKeys(body) else {}
		local units = if memory and memory.units then memory.units(body) else 1
		local warm = 0
		for _, key in keys do
			if open[key] then
				warm += 1
			end
		end
		return math.max(units, #keys), warm, keys
	end
	do
		for name, active in resource do
			if active then
				local opened = holding[name] or 0
				local file = root .. "/queue/" .. name .. ".txt"
				local promised, warm, keys =
					demand(if markers and not fs.exists(file) then markers .. "/" .. name .. ".txt" else file)
				for _, key in keys do
					owners[key] = owners[key] or name
				end
				slots -= math.max(opened, promised) - 1
				reserved += math.max(0, promised - math.max(opened, warm))
			end
		end
	end
	local resourceHolders = table.clone(resource)
	local remaining = slots
	for _, active in resource do
		if active then
			remaining -= 1
		end
	end
	local lightHolders = table.clone(light)
	local available = if policy.lightSlots then policy.lightSlots() else math.huge
	assert(available >= 0 and (available == math.huge or available % 1 == 0), "expected nonnegative headless slots")
	for _, active in light do
		if active then
			available -= 1
		end
	end
	local interval = policy.startInterval or (if policy.landingFirst == false then 0 else 60)
	local last = tonumber(Files.readFile(root .. "/last-start") or "") or -math.huge
	local busy: string? = if #pending > 0 and not solo then pressure(policy, repo, root, deps) else nil
	for _, brief in pending do
		local name = brief.name
		if
			(claim and name ~= claim and (solo or not (continuing[name] or resumes[name])))
			or known[name] == true
			or (if brief.resource then resource[name] else light[name]) ~= nil
		then
			continue
		end
		local fresh = not continuing[name] and not resumes[name]
		if not solo and fresh and unfinished[1] and not urgent(brief.brief) then
			deps.print("HELD " .. name .. ": " .. unfinished[1])
			continue
		end
		if busy or (not solo and now - last < interval) then
			deps.print(("HELD %s: %s"):format(name, busy or "helper start interval"))
			continue
		end
		if holdForHelpers(name) then
			continue
		end
		if not brief.resource then
			if available <= 0 then
				deps.print("HELD " .. name .. ": " .. slotHolders(lightHolders))
				continue
			end
			available -= 1
			lightHolders[name] = true
			selected[name] = true
			helpersRemaining -= 1
			last = now
			continue
		end
		local cost, warm, keys = demand(brief.brief)
		local blocked: string? = nil
		for _, key in keys do
			if owners[key] and owners[key] ~= brief.name then
				blocked = key .. " held by " .. owners[key]
				break
			end
		end
		if blocked then
			deps.print("HELD " .. brief.name .. ": " .. blocked)
			continue
		end
		if cost > remaining then
			deps.print("HELD " .. brief.name .. ": " .. slotHolders(resourceHolders))
			continue
		end
		if memory then
			local sample = if deps.memory then deps.memory() else nil
			local required = math.max(1, reserved + cost - warm) * memory.minimumBytes
			local refusal: string? = nil
			if not sample then
				refusal = "host memory unknown"
			elseif sample.hold then
				refusal = sample.hold
			elseif sample.swapFraction > memory.maximumSwap then
				refusal = ("swap %.1f%% exceeds %.1f%%"):format(sample.swapFraction * 100, memory.maximumSwap * 100)
			elseif sample.availableBytes < required then
				refusal = ("available memory %.0f bytes below %.0f required"):format(sample.availableBytes, required)
			end
			if refusal then
				deps.print(("HELD %s: %s"):format(brief.name, refusal))
				continue
			end
		end
		selected[brief.name] = true
		helpersRemaining -= 1
		for _, key in keys do
			owners[key] = brief.name
		end
		resourceHolders[brief.name] = true
		reserved += cost - warm
		remaining -= cost
		last = now
	end
	if claim then
		assert(selected[claim] and known[claim] ~= true, "native claim unavailable: " .. claim)
		local directory = assert(doing)
		local tree = trees .. "/" .. claim
		assert(not fs.exists(tree), "worktree path already exists: " .. tree)
		local add = { "git", "worktree", "add", "-b", policy.branchPrefix .. claim, "--", tree, policy.main }
		deps.run(if policy.worktreeCommand then policy.worktreeCommand(add) else add, repo)
		fs.createDirectory(directory, { makeParents = true })
		local claimed = directory .. "/" .. claim .. ".txt"
		fs.move(root .. "/queue/" .. claim .. ".txt", claimed)
		Files.writeFile(claimed, fs.readFileToString(claimed))
		if not solo then
			Files.writeFile(root .. "/last-start", tostring(deps.now()))
		end
		return
	end
	local waiting: { string } = {}
	local started: { [string]: boolean } = {}
	for _, brief in pending do
		local deadline = if resumes[brief.name] then deadlines[brief.name] else nil
		if continuing[brief.name] or (deadline and latest[brief.name].requested) then
			deadline = deps.now() + brief.cap
		end
		local eligible = known[brief.name] ~= true and (not deadline or deps.now() < deadline)
		if eligible and selected[brief.name] then
			if solo then
				deps.print("SOLO " .. brief.name .. ": claim directly")
			elseif secondary and binary then
				local run = launch(policy, repo, trees, root, brief, secondary, binary, deadline, deps)
				table.insert(runs, run)
				saveRuns(root, runs)
				fs.remove(root .. "/tick.lock/starting")
				Files.writeFile(root .. "/last-start", tostring(deps.now()))
				started[brief.name] = true
				deps.print(brief.name .. "\tstarted\t" .. run.lane.report)
			else
				local model = Queue.model(deps.primary.models, brief.model)
				table.insert(waiting, ("%s (%s%s)"):format(brief.name, model, if deadline then ", in place" else ""))
			end
		end
	end
	if reason and #waiting > 0 then
		deps.print(waitingLine(deps.primary, reason, waiting))
	end
	local stall = policy.stall
	local waitingLimit = if stall then stall.waiting else nil
	if waitingLimit then
		local modified = assert(deps.modified, "supply a modified function to report stalled briefs")
		for _, brief in pending do
			local since = if started[brief.name] or known[brief.name] then nil else modified(brief.brief)
			if since and deps.now() - since >= waitingLimit then
				deps.print(("STALLED %s waited %ds: %s"):format(brief.name, deps.now() - since, brief.brief))
			end
		end
	end
	local resourceLimit = if stall then stall.resource else nil
	if resourceLimit then
		local resources: { ResourceProcess } = if deps.resources then deps.resources() else {}
		for _, item in resources do
			if not item.path and item.age >= resourceLimit then
				deps.print(
					("STALLED %s PID %d has had no open document for %ds"):format(policy.resource, item.pid, item.age)
				)
			end
		end
	end
	observeIdle(root, deps)
end

local function helperPrompt(policy: Policy, repo: string, trees: string, root: string, name: string, deps: Deps): string
	local setup = assert(policy.prompt, "prompt not configured")
	assert(name:match("^[%w][%w_%.%-]*$"), "invalid lane name")
	local markers = assert(markerDirectory(policy, root), "native claims not configured")
	local file = markers .. "/" .. name .. ".txt"
	assert(fs.exists(file), name .. " is not claimed: claim it first")
	local brief, problem = parseBrief(policy, name, file, function()
		return Objectives.anchors(Files.readFile(repo .. "/" .. (policy.objectives or "")) or "")
	end, repo, deps, true)
	assert(brief, problem)
	local effort = Queue.effort(deps.primary.efforts, brief.model, brief.effort)
	local lines = {
		"model: " .. Queue.model(deps.primary.models, brief.model) .. (if effort then ", effort: " .. effort else ""),
		("Load and follow the `%s` skill."):format(setup.skill),
		("Brief: %s (read all of it; cap %s)."):format(file, span(brief.cap)),
		("Work only in %s/%s on branch %s%s."):format(trees, name, policy.branchPrefix, name),
		if brief.resource
			then ("Assigned %s: the one the brief names."):format(policy.resource)
			else "Headless: use no " .. policy.resource .. ".",
	}
	local body = fs.readFileToString(file)
	local tree = trees .. "/" .. name
	local skills = PackageSkills.prompt(fs, if fs.exists(tree) then tree else repo)
	if skills then
		table.insert(lines, skills)
	end
	local headers: { string } = setup.headers or {}
	for _, header in headers do
		local value = ("\n" .. body):match("\n" .. header .. ": *([^\n]*)")
		if value then
			table.insert(lines, ("%s: %s"):format(header, value))
		end
	end
	table.insert(lines, "Never: " .. setup.never .. (if setup.neverAddition then " " .. setup.neverAddition else ""))
	table.insert(
		lines,
		"Write the report to " .. root .. "/reports/" .. name .. ".txt, starting with " .. Reports.SUMMARY .. "."
	)
	table.insert(lines, "End with that summary block as your final message.")
	return table.concat(lines, "\n")
end

local function admit(policy: Policy, repo: string, file: string, deps: Deps): string?
	local name = file:match("([^/]+)%.txt$")
	if not name then
		return "supply a brief named <lane>.txt"
	end
	local _, problem = parseBrief(policy, name, file, function()
		return Objectives.anchors(Files.readFile(repo .. "/" .. (policy.objectives or "")) or "")
	end, repo, deps)
	if not problem and not urgent(file) then
		for _, line in blockers(policy, repo .. "/" .. policy.stateDir, deps) do
			deps.print("WARN " .. name .. " held by " .. line)
		end
	end
	local stacked = deps.stacked
	if not problem and stacked then
		local bases = stacked(repo, policy.branchPrefix .. name, policy.main, policy.branchPrefix)
		if #bases > 0 then
			deps.print(
				("WARN %s is based on lane %s, not %s; it cannot land until they do, so restack it onto %s first"):format(
					name,
					table.concat(bases, ", "),
					policy.main,
					policy.main
				)
			)
		end
	end
	return problem
end

local function close(policy: Policy, trees: string, root: string, pid: number, deps: Deps): string?
	local resources = assert(deps.resources, "supply a resources function to close a resource")
	local signal = assert(deps.signal, "supply a signal function to close a resource")
	local identity = deps.identity(pid)
	local held: ResourceProcess? = nil
	for _, item in resources() do
		if item.pid == pid then
			held = item
		end
	end
	if not held then
		return ("PID %d is not one of the %s processes"):format(pid, policy.resource)
	end
	local tree, name = laneOf(held.path or "", ownerRoots(policy, trees))
	local document = held.path or ""
	local function finish(): string?
		if not identity or identity ~= deps.identity(pid) or not signal(pid, "TERM") then
			return ("PID %d could not be closed"):format(pid)
		end
		deps.print(("CLOSED %s PID %d unsaved: %s"):format(policy.resource, pid, document))
		terminate({ { pid = pid, identity = identity } }, deps)
		return nil
	end
	if not tree or not name then
		if deps.withExternalClose then
			return deps.withExternalClose(held, finish)
		end
		return ("PID %d has no open document in a lane worktree"):format(pid)
	end
	local live = marked(markerDirectory(policy, root), name) or deps.helpers(trees)[name] ~= nil
	for _, run in readRuns(root, policy.legacyHarness or deps.primary.engine) do
		local lane = run.lane
		live = live or (lane.name == name and lane.pid ~= nil and run.identity == deps.identity(lane.pid))
	end
	if live then
		local resolve = deps.realpath
		local owner = if resolve then resolve(tree) else nil
		local cwd = if resolve then resolve(".") else nil
		if not owner or not cwd or (cwd ~= owner and cwd:sub(1, #owner + 1) ~= owner .. "/") then
			return ("PID %d belongs to %s, which has not finished"):format(pid, name)
		end
	end
	return finish()
end

local function requestContinuation(
	policy: Policy,
	repo: string,
	trees: string,
	root: string,
	name: string,
	note: string,
	deps: Deps
)
	assert(name:match("^[%w][%w_%.%-]*$"), "invalid lane name")
	assert(note:find("%S") and not note:find("%c"), "supply a one-line operator note")
	local runs = readRuns(root, policy.legacyHarness or deps.primary.engine)
	local latest: Run? = nil
	for _, run in runs do
		if run.lane.name == name then
			latest = run
		end
	end
	local brief = root .. "/queue/" .. name .. ".txt"
	local markers = markerDirectory(policy, root)
	local marker = if markers and marked(markers, name) then markers .. "/" .. name .. ".txt" else nil
	local report = root .. "/reports/" .. name .. ".txt"
	assert(LaneProcess.reported(report) and fs.metadata(report).size > 0, "lane has no report")
	if not latest then
		local parsed, problem = parseBrief(policy, name, marker or brief, function()
			return Objectives.anchors(Files.readFile(repo .. "/" .. assert(policy.objectives)) or "")
		end, repo, deps, true)
		local original = assert(parsed, problem)
		local native: Run = {
			lane = { name = name, startedAt = deps.now(), report = report, status = "reported" },
			resource = original.resource,
			cap = original.cap,
			engine = deps.primary.engine,
		}
		table.insert(runs, native)
		latest = native
	end
	local run = assert(latest)
	local lane = run.lane
	local active = lane.pid and deps.identity(lane.pid)
	assert(
		not (active and (not run.identity or active == run.identity)) and deps.helpers(trees)[name] == nil,
		"lane is running"
	)
	local tree = trees .. "/" .. name
	assert(fs.exists(tree) and fs.type(tree) == "dir", "missing lane worktree")
	local land = root .. "/land-queue"
	local landing = LandQueue.laneState(land, name)
	assert(not landing.landed, "lane has landed")
	assert(not landing.waiting and not landing.running, "lane is queued for landing")
	assert(not marker or not fs.exists(brief), "conflicting lane briefs")
	local body = fs.readFileToString(marker or brief)
	local n = 1
	local function archive(): string
		return root .. "/reports/" .. name .. "." .. n .. ".txt"
	end
	while
		fs.exists(archive())
		or fs.exists(root .. "/queue/" .. name .. "." .. n .. ".txt")
		or fs.exists(tree .. "." .. n)
	do
		n += 1
	end
	local amended = body .. "\nOperator note: " .. note .. "\n"
	Files.writeFile(brief, amended)
	local archived = archive()
	local moved = false
	local ok, problem = pcall(function()
		fs.move(lane.report, archived)
		moved = true
		if marker then
			fs.remove(marker)
		end
		run.requested = true
		saveRuns(root, runs)
		local saved = readRuns(root, policy.legacyHarness or deps.primary.engine)
		local recorded = saved[assert(table.find(runs, run))]
		assert(
			recorded and recorded.lane.name == name and recorded.requested,
			"continuation was not recorded for " .. name
		)
	end)
	if not ok then
		if moved then
			fs.move(archived, lane.report)
		end
		if marker then
			if not fs.exists(marker) then
				Files.writeFile(marker, body)
			end
			fs.remove(brief)
		else
			Files.writeFile(brief, body)
		end
		error(problem)
	end
end

local function releaseReasonNote(reason: string): string
	return ('Keep the release reason in your report for the reviewer: "%s".'):format(reason)
end

local function restackAfterConflict(
	policy: Policy,
	repo: string,
	trees: string,
	root: string,
	name: string,
	deps: Deps,
	reason: string?
)
	local rule = assert(policy.restack)
	local ok, problem = pcall(function()
		local status = deps.run({ "git", "status", "--porcelain", "--untracked-files=all" }, trees .. "/" .. name)
		assert(status == "", "its worktree has changes")
		local note = if reason then rule.note .. " " .. releaseReasonNote(reason) else rule.note
		requestContinuation(policy, repo, trees, root, name, note, deps)
	end)
	deps.print(
		if ok
			then ("RESTACK %s: landing hit a rebase conflict, so a continuation is queued"):format(name)
			else ("HELD %s: landing hit a rebase conflict and %s; restack it by hand"):format(
				name,
				(tostring(problem):gsub("^%S+:%d+: ", ""))
			)
	)
end

function Queue.relaneName(name: string): string
	local number, rest = name:match("^(%d+r*)(%-.+)$")
	return if number and rest then number .. "r" .. rest else name .. "-r"
end

local function relane(policy: Policy, repo: string, trees: string, root: string, name: string, deps: Deps): string
	local rule = assert(policy.relane, "relane not configured")
	assert(name:match("^[%w][%w_%.%-]*$"), "invalid lane name")
	local claimed = assert(policy.owners and policy.owners.markers, "native claims not configured")
	local found: { string } = {}
	for _, directory in { claimed, rule.landing } do
		local candidate = root .. "/" .. directory .. "/" .. name .. ".txt"
		if fs.exists(candidate) then
			table.insert(found, candidate)
		end
	end
	assert(#found > 0, name .. " has no claim or landing marker")
	assert(#found == 1, name .. " has both a claim and a landing marker")
	local marker = found[1]
	local fresh = Queue.relaneName(name)
	for _, directory in { "queue", claimed, rule.landing, rule.hold } do
		assert(
			not fs.exists(root .. "/" .. directory .. "/" .. fresh .. ".txt"),
			fresh .. " already exists in " .. directory
		)
	end
	local parked = root .. "/" .. rule.hold .. "/" .. name .. ".txt"
	assert(not fs.exists(parked), name .. " is already held at " .. parked)
	assert(deps.helpers(trees)[name] == nil, name .. " has a live helper")
	for _, run in readRuns(root, policy.legacyHarness or deps.primary.engine) do
		local pid = run.lane.pid
		local live = run.lane.name == name and pid ~= nil and run.identity ~= nil and deps.identity(pid) == run.identity
		assert(not live, name .. " has a live worker")
	end
	local land = root .. "/land-queue"
	assert(not LandQueue.laneState(land, name).running, name .. " is landing now; relane it after its batch is decided")
	local tree = trees .. "/" .. name
	local branch = policy.branchPrefix .. name
	if fs.exists(tree) then
		local status = deps.run({ "git", "status", "--porcelain", "--untracked-files=all" }, tree)
		assert(status == "", name .. " has uncommitted changes in " .. tree)
	end
	local commits: { string } = {}
	local shas: { string } = {}
	local log =
		deps.run({ "git", "log", "--reverse", "--format=%H %s", policy.main .. "..refs/heads/" .. branch, "--" }, repo)
	for line in log:gmatch("[^\n]+") do
		table.insert(commits, line)
		table.insert(shas, (line:match("^(%x+)") or line))
	end
	local body = fs.readFileToString(marker):gsub("\r\n", "\n")
	local trunk = if deps.revision then deps.revision(repo, policy.main) else nil
	local header: { string } = {}
	for line in (body:match("^(.-)\n\n") or body):gmatch("[^\n]+") do
		table.insert(header, if trunk and line:match("^verified:") then "verified: " .. trunk else line)
	end
	local reason = LandQueue.withdraw(land, name)
	local steps: { string } = {
		("Relane: lane %s was retired unmerged to keep its branch inside the age limit, so its worktree and branch were deleted. Carry its work onto fresh %s."):format(
			name,
			policy.main
		),
	}
	if #commits > 0 then
		table.insert(steps, ("- Cherry-pick these commits in order onto %s:"):format(policy.main))
		for _, line in commits do
			table.insert(steps, "  - " .. line)
		end
		table.insert(steps, "- Resolve each conflict keeping both sides' intent.")
	else
		table.insert(steps, ("- It had no commits ahead of %s; do the original brief's work."):format(policy.main))
	end
	table.insert(steps, ("- The original brief is %s and its report is %s/reports/%s.txt."):format(parked, root, name))
	table.insert(steps, "- Rerun the original brief's checks and write your report.")
	if reason and reason ~= "" then
		table.insert(steps, "- " .. releaseReasonNote(reason))
	end
	table.insert(steps, "- The reviewer enqueues after review.")
	local brief = root .. "/queue/" .. fresh .. ".txt"
	Files.writeFile(brief, table.concat(header, "\n") .. "\n\n" .. table.concat(steps, "\n") .. "\n")
	local deleted, problem = pcall(function()
		if fs.exists(tree) then
			deps.run({ "git", "worktree", "remove", "--", tree }, repo)
		end
		deps.run({ "git", "branch", "-D", branch }, repo)
	end)
	if not deleted then
		fs.remove(brief)
		if reason then
			LandQueue.enqueue(land, name, if reason == "" then nil else reason)
		end
		error(problem, 0)
	end
	local note = ("Relaned as %s: worktree and branch deleted unmerged; carry commits %s\n"):format(
		fresh,
		if #shas > 0 then table.concat(shas, " ") else "none"
	)
	fs.createDirectory(root .. "/" .. rule.hold, { makeParents = true })
	Files.writeFile(parked, body .. (if body:sub(-1) == "\n" then "" else "\n") .. note)
	fs.remove(marker)
	return ("RELANED %s as %s: %d commits to carry, brief %s"):format(name, fresh, #commits, brief)
end

local USAGE =
	"usage: lanes mode [solo|hands|delegated] | tick [--dry-run] | status | wait [--block [--timeout <s>]] | read LANE | admit BRIEF | claim LANE | prompt LANE | close PID | continue LANE NOTE | relane LANE"

function Queue.action(argv: { string }): (string, string?, string?)
	if argv[2] == "wait" and argv[3] == "--block" then
		local seconds = tonumber(argv[5] or "")
		assert(
			#argv == 3 or (#argv == 5 and argv[4] == "--timeout" and seconds and seconds >= 0 and seconds < math.huge),
			USAGE
		)
		return "wait", "--block", argv[5]
	end
	if argv[2] == "mode" and (#argv == 2 or #argv == 3) then
		return "mode", argv[3], nil
	end
	if #argv == 4 and argv[2] == "continue" then
		return "continue", argv[3], argv[4]
	end
	if #argv == 3 and argv[2] == "tick" and argv[3] == "--dry-run" then
		return "preview", nil, nil
	end
	if
		#argv == 3
		and (
			argv[2] == "admit"
			or argv[2] == "read"
			or argv[2] == "claim"
			or argv[2] == "close"
			or argv[2] == "prompt"
			or argv[2] == "relane"
		)
	then
		return argv[2], argv[3], nil
	end
	assert(#argv == 2 and (argv[2] == "tick" or argv[2] == "status" or argv[2] == "wait"), USAGE)
	return argv[2], nil, nil
end

function Queue.run(
	policy: Policy,
	action: string,
	repo: string,
	trees: string,
	deps: Deps,
	target: string?,
	note: string?
)
	assert(deps.primary.engine:match("^[%w][%w_%.%-]*$"), "expected a primary harness name")
	local named: { [string]: boolean } = { [deps.primary.engine] = true }
	for _, harness in Queue.secondaries(deps) do
		assert(
			harness.engine:match("^[%w][%w_%.%-]*$") and not named[harness.engine],
			"expected a distinct secondary harness name"
		)
		named[harness.engine] = true
	end
	assert(policy.resource:match("^[%w_]+$"), "invalid brief resource header")
	local caps = policy.caps
	assert(not policy.reportedIdleSeconds or policy.reportedIdleSeconds > 0, "expected positive reported idle interval")
	assert(
		not policy.landingPause or (policy.landingPause.keep >= 0 and policy.landingPause.keep % 1 == 0),
		"expected a nonnegative whole number of helpers to keep during a landing"
	)
	assert(
		policy.pruneContinuations == nil
			or policy.pruneContinuations == "landed"
			or policy.pruneContinuations == "missing",
		"expected pruneContinuations to be landed or missing"
	)
	assert(
		caps.minimum >= 60 and caps.minimum <= caps.maximum and caps.maximum < math.huge,
		"expected lane cap bounds of at least one minute"
	)
	assert(not caps.open or (caps.open >= caps.maximum and caps.open < math.huge), "expected a finite open cap")
	assert(
		(policy.unreadSeconds or 0) >= 0 and (policy.unresolvedSeconds or 0) >= 0 and (policy.startInterval or 0) >= 0,
		"expected nonnegative lane intervals"
	)
	local root = repo .. "/" .. policy.stateDir
	if action == "mode" and not target then
		deps.print(Queue.dispatchMode(root, policy.defaultMode))
		return
	end
	if action == "wait" then
		waitForLane(
			root,
			assert(deps.wait, "supply a wait function"),
			deps.print,
			if target == "--block"
				then {
					timeout = tonumber(note or ""),
					now = deps.now,
					release = releaseDir(policy, repo),
					identity = deps.identity,
				}
				else nil
		)
		return
	end
	if action == "status" or action == "preview" then
		cycle(policy, repo, trees, root, action, deps)
		return
	end
	if action == "read" then
		deps.print(Reports.acknowledge(Reports.store(root), assert(target, USAGE)))
		return
	end
	if action == "prompt" then
		deps.print(helperPrompt(policy, repo, trees, root, assert(target, USAGE), deps))
		return
	end
	if action == "admit" then
		local problem = admit(policy, repo, assert(target, USAGE), deps)
		assert(not problem, problem)
		return
	elseif action == "close" then
		local problem = close(policy, trees, root, LaneProcess.parsePid(assert(target, USAGE)), deps)
		assert(not problem, problem)
		return
	end
	assert(
		action == "tick" or action == "continue" or action == "claim" or action == "mode" or action == "relane",
		USAGE
	)
	fs.createDirectory(root .. "/queue", { makeParents = true })
	fs.createDirectory(root .. "/reports", { makeParents = true })
	local lock = root .. "/tick.lock"
	local function drainLandings(restack: LandQueue.Restack?)
		local revision = deps.revision
		LandQueue.drain(
			root .. "/land-queue",
			repo,
			deps.land,
			deps.print,
			deps.identity,
			if revision
				then function(lane: string): string?
					return revision(repo, "refs/heads/" .. policy.branchPrefix .. lane)
				end
				else nil,
			restack,
			policy.maxBatch,
			if deps.branchCreated
				then function(lane: string): number?
					return assert(deps.branchCreated)(repo, policy.branchPrefix .. lane)
				end
				else nil,
			function(lane: string): string?
				local tree = trees .. "/" .. lane
				local attached, head = pcall(deps.run, { "git", "symbolic-ref", "--quiet", "HEAD" }, tree)
				if not attached or head:match("^%s*(.-)%s*$") ~= "refs/heads/" .. policy.branchPrefix .. lane then
					return "its worktree is mid-rebase or off its branch"
				end
				local listed, status =
					pcall(deps.run, { "git", "status", "--porcelain", "--untracked-files=all" }, tree)
				return if listed and status == "" then nil else "its worktree has changes"
			end,
			deps.now
		)
	end
	local acquired, refusal = pcall(function()
		fs.createDirectory(lock)
	end)
	if not acquired then
		if not fs.exists(lock) then
			error(refusal, 0)
		end
		if action == "tick" then
			drainLandings(if policy.restack
				then function(lane: string)
					deps.print(
						("HELD %s: landing hit a rebase conflict while %s was held; restack it by hand"):format(
							lane,
							lock
						)
					)
				end
				else nil)
		end
		error(
			("%s is held by another tick or claim%s; rerun after it finishes, or remove it if neither is running"):format(
				lock,
				if action == "tick" then ", so this tick only started queued landings" else ""
			),
			0
		)
	end
	local claimed: string? = nil
	local ok, problem = pcall(function()
		if action == "mode" then
			assert(target == "solo" or target == "hands" or target == "delegated", USAGE)
			assert(
				target == "delegated" or (policy.owners and policy.owners.nativeClaims and policy.owners.markers),
				"solo and hands require direct claims"
			)
			Files.writeFile(root .. "/dispatch-mode", target .. "\n")
			deps.print(target)
			return
		end
		if action == "claim" then
			assert(
				policy.owners and policy.owners.nativeClaims and policy.owners.markers,
				"native claims not configured"
			)
			local name = assert(target, USAGE)
			assert(name:match("^[%w][%w_%.%-]*$"), "invalid lane name")
			local limit = policy.maxWaitingLandings
			local waiting = if limit then LandQueue.waiting(root .. "/land-queue") else 0
			assert(
				not limit or waiting <= limit,
				("the landing queue holds %d waiting entries, more than %d; let landing absorb them before claiming %s"):format(
					waiting,
					limit or 0,
					name
				)
			)
			local problem = admit(policy, repo, root .. "/queue/" .. name .. ".txt", deps)
			assert(not problem, problem)
			cycle(policy, repo, trees, root, action, deps, name)
			claimed = name
			return
		end
		if action == "continue" then
			requestContinuation(policy, repo, trees, root, assert(target, USAGE), assert(note, USAGE), deps)
			deps.print("QUEUED continuation for " .. assert(target))
			return
		end
		if action == "relane" then
			deps.print(relane(policy, repo, trees, root, assert(target, USAGE), deps))
			return
		end
		local ticked, failure = pcall(function()
			drainLandings(if policy.restack
				then function(lane: string, reason: string?)
					restackAfterConflict(policy, repo, trees, root, lane, deps, reason)
				end
				else nil)
			cycle(policy, repo, trees, root, action, deps)
		end)
		local yielded, refusal = pcall(yieldToLanding, policy, root, deps)
		assert(yielded or ticked, tostring(failure) .. "\n" .. tostring(refusal))
		if not ticked or not yielded then
			error(if ticked then tostring(refusal) else tostring(failure), 0)
		end
	end)
	local starting = Files.readFile(lock .. "/starting")
	if starting then
		error(("check launch of %s before removing %s: %s"):format(starting, lock, tostring(problem)), 0)
	end
	fs.removeDirectory(lock)
	if not ok then
		error(problem, 0)
	end
	if claimed then
		local tree = trees .. "/" .. claimed
		local setup = policy.setup
		if setup then
			local set, failure = pcall(deps.run, setup, tree)
			if not set then
				error(
					("claimed %s, but setup failed in %s: %s; rerun %s there before starting the worker"):format(
						claimed,
						tree,
						tostring(failure),
						table.concat(setup, " ")
					),
					0
				)
			end
		end
		deps.print("CLAIMED " .. claimed)
	end
end

export type HostConfig = {
	primary: NativeHarness,
	secondary: Harness?,
	secondaries: { Harness }?,
	memory: (() -> Memory?)?,
	resources: (() -> { ResourceProcess })?,
	peers: Peers.Policy,
	landCommand: { string },
	idle: (() -> { Idle })?,
	executable: (string) -> string?,
	capture: (({ string }, process.ProcessRunOptions?) -> process.ProcessResult)?,
}

function Queue.host(config: HostConfig): Deps
	local capture: ({ string }, process.ProcessRunOptions?) -> process.ProcessResult = config.capture or process.run
	return {
		load = Load.probe(capture),
		bootTime = function()
			local result = capture({ "sysctl", "-n", "kern.boottime" })
			return if Command.passed(result) then tonumber(result.stdout:match("sec = (%d+)") or "") else nil
		end,
		primary = config.primary,
		secondary = config.secondary,
		secondaries = config.secondaries,
		idle = config.idle,
		executable = config.executable,
		memory = config.memory,
		resources = config.resources,
		realpath = function(directory)
			local result = capture({ "realpath", directory })
			return if Command.passed(result) then (result.stdout:gsub("\n$", "")) else nil
		end,
		signal = function(pid, signal)
			return Command.passed(capture({ "kill", "-" .. signal, tostring(pid) }))
		end,
		wait = function(seconds)
			task.wait(seconds)
		end,
		created = function(path)
			local ok, metadata = pcall(fs.metadata, path)
			return if ok then math.floor(metadata.created:toSeconds()) else nil
		end,
		modified = function(path)
			local ok, metadata = pcall(fs.metadata, path)
			return if ok then math.floor(metadata.modified:toSeconds()) else nil
		end,
		behind = function(repo, revision, trunk)
			local onTrunk = capture({ "git", "merge-base", "--is-ancestor", revision, trunk }, { cwd = repo })
			if not Command.passed(onTrunk) then
				return nil
			end
			local count = capture({ "git", "rev-list", "--count", revision .. ".." .. trunk }, { cwd = repo })
			return if Command.passed(count) then tonumber((count.stdout:gsub("%s", ""))) else nil
		end,
		ahead = function(repo, branch, trunk)
			local count = capture(
				{ "git", "rev-list", "--count", trunk .. "..refs/heads/" .. branch, "--" },
				{ cwd = repo }
			)
			return if Command.passed(count) then tonumber((count.stdout:gsub("%s", ""))) else nil
		end,
		revision = function(repo, ref)
			local result = capture({ "git", "rev-parse", "--verify", "--quiet", ref .. "^{commit}" }, { cwd = repo })
			return if Command.passed(result) then result.stdout:match("^(%x+)%s*$") else nil
		end,
		stacked = function(repo, branch, trunk, prefix)
			local listed = capture(
				{ "git", "for-each-ref", "--format=%(refname)", "refs/heads/" .. prefix },
				{ cwd = repo }
			)
			local found: { string } = {}
			if not Command.passed(listed) then
				return found
			end
			local function contains(ancestor: string, descendant: string): boolean
				return Command.passed(
					capture({ "git", "merge-base", "--is-ancestor", ancestor, descendant }, { cwd = repo })
				)
			end
			local own = "refs/heads/" .. branch
			for ref in listed.stdout:gmatch("[^\n]+") do
				if ref ~= own and contains(ref, own) and not contains(ref, trunk) and not contains(own, ref) then
					table.insert(found, ref:sub(#prefix + 12))
				end
			end
			table.sort(found)
			return found
		end,
		hygiene = hygiene,
		now = function()
			return os.time()
		end,
		tree = function(pid)
			return LaneProcess.processes(pid, capture)
		end,
		identity = function(pid)
			return (Files.processState(pid))
		end,
		helpers = function(trees)
			return Peers.real(config.peers, trees .. "/").helpers()
		end,
		print = print,
		run = function(argv, cwd)
			local result = capture(argv, { cwd = cwd, timeout = 900 })
			assert(Command.passed(result), argv[1] .. ": " .. result.stderr)
			return result.stdout
		end,
		land = function(repo, entries, output)
			local argv = {
				"/bin/sh",
				"-c",
				'log=$1; shift; nohup "$@" </dev/null >"$log" 2>&1 & echo $!',
				"landing",
				output,
				"/bin/sh",
				"-c",
				[[
base=${1%.log}; shift
while test -f "$base.running"; do
	if test -f "$base.pid" && read -r owner <"$base.pid" && test "$owner" = "$$"; then
		exec "$@"
	fi
	sleep 0.1
done
]],
				"landing",
				output,
			}
			table.move(config.landCommand, 1, #config.landCommand, #argv + 1, argv)
			table.insert(argv, "--")
			for _, entry in entries do
				table.insert(argv, entry.name)
				table.insert(argv, entry.reason or "")
			end
			local result = capture(argv, { cwd = repo })
			assert(Command.passed(result), result.stderr)
			return LaneProcess.parsePid(result.stdout:match("^%s*(%d+)%s*$") or "")
		end,
	}
end

return Queue
