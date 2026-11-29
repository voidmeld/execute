--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Peers = require("./lane-peers")
local hygiene = require("./lane-hygiene-host")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local Lanes = require("../../extensions/luau/lanes")

export type Harness = {
	engine: string,
	command: string?,
	model: string,
	args: (string, string, string) -> { string },
	reportOnStdout: boolean,
	exhaustedUntil: (string, number) -> number?,
}
export type Policy = {
	stateDir: string,
	resource: string,
	slots: () -> number,
	caps: { [string]: number },
	main: string,
	branchPrefix: string,
	extraManagedRoots: { string }?,
	legacyHarness: string?,
	worktreeCommand: (({ string }) -> { string })?,
}
export type Idle = { id: string, message: string }
local Queue = {}
type Brief = { name: string, brief: string, resource: boolean, cap: number }
type Run = {
	lane: Lanes.Run,
	resource: boolean,
	cap: number,
	identity: string?,
	engine: string,
	exhaustedUntil: number?,
	legacy: boolean?,
}

export type Deps = {
	land: LandQueue.Land,
	now: () -> number,
	hygiene: (Lanes.Hygiene, (string) -> boolean, (string) -> ()) -> (),
	identity: (number) -> string?,
	idle: (() -> { Idle })?,
	helpers: (trees: string) -> { [string]: boolean },
	primary: Harness,
	secondary: Harness?,
	executable: (string) -> string?,
	run: ({ string }, string) -> string,
	print: (string) -> (),
}

local function parseBrief(policy: Policy, name: string, path: string): (Brief?, string?)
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
	local assignment = false
	for line in rest:gmatch("[^\n]+") do
		local limit = line:match("^cap: *(.-) *$")
		if limit then
			if cap or not policy.caps[limit] then
				return nil, "invalid or repeated cap: " .. limit
			end
			cap = policy.caps[limit]
		elseif line:find("%S") then
			assignment = true
		end
	end
	if not cap or not assignment then
		return nil, "supply a time cap and a helper assignment"
	end
	return { name = name, brief = path, resource = resource == "yes", cap = cap }, nil
end

local function briefs(policy: Policy, directory: string, known: { [string]: boolean }): ({ Brief }, { string })
	local pending: { Brief } = {}
	local invalid: { string } = {}
	if fs.exists(directory) then
		for _, entry in fs.listDirectory(directory) do
			local name = entry.name:match("^(.*)%.txt$")
			if not name or entry.type ~= "file" or known[name] ~= nil then
				continue
			end
			local path = directory .. "/" .. entry.name
			local brief, reason = parseBrief(policy, name, path)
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
			exhaustedUntil = if exhausted then assert(tonumber(exhausted)) else nil,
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
			if run.exhaustedUntil then tostring(run.exhaustedUntil) else nil,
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
	return harness.exhaustedUntil(
		buffer.readstring(bytes, 0, count),
		math.min(now, math.floor(metadata.modified:toSeconds()))
	)
end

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
	if deadline then
		assert(fs.exists(tree), "missing worktree for continuation: " .. tree)
		assert(not fs.exists(report) or fs.metadata(report).size == 0, "report already exists: " .. report)
		input = base .. ".resume"
		Files.writeFile(
			input,
			fs.readFileToString(brief.brief)
				.. "\nContinue from the commits and uncommitted work in this worktree. The original lane cap ends at "
				.. os.date("!%Y-%m-%d %H:%M:%S UTC", deadline)
				.. ".\n"
		)
	else
		assert(not fs.exists(tree), "worktree path already exists: " .. tree)
		assert(not fs.exists(report), "report already exists: " .. report)
		local add = { "git", "worktree", "add", "-b", policy.branchPrefix .. name, "--", tree, policy.main }
		deps.run(if policy.worktreeCommand then policy.worktreeCommand(add) else add, repo)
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
		table.unpack(harness.args(tree, report, harness.model)),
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

local function cycle(policy: Policy, repo: string, trees: string, root: string, action: string, deps: Deps)
	local tick = action == "tick"
	local runs = readRuns(root, policy.legacyHarness or deps.primary.engine)
	local latest: { [string]: Run } = {}
	local deadlines: { [string]: number } = {}
	for _, run in runs do
		local name = run.lane.name
		latest[name] = run
		deadlines[name] = deadlines[name] or run.lane.startedAt + run.cap
	end
	local known: { [string]: boolean } = {}
	local resource: { [string]: boolean } = {}
	local resumes: { [string]: Brief } = {}
	local secondary = deps.secondary
	local marker = if secondary then root .. "/" .. secondary.engine .. "-exhausted-until" else nil
	local untilTime = assert(tonumber((if marker then Files.readFile(marker) else nil) or "0"))
	local previousUntil = untilTime
	local now = deps.now()
	local listing: { string } = {}
	local changed = false
	for _, run in runs do
		local lane = run.lane
		if latest[lane.name] ~= run then
			continue
		end
		local alive = lane.pid ~= nil and run.identity ~= nil and deps.identity(lane.pid) == run.identity
		local harness = if secondary and run.engine == secondary.engine then secondary else deps.primary
		local status = Lanes.classify({
			startedAt = deadlines[lane.name] - run.cap,
			alive = alive,
			reported = (not alive or not harness.reportOnStdout) and LaneProcess.reported(lane.report) and fs.metadata(
				lane.report
			).size > 0,
		}, now, run.cap)
		if not alive and (lane.pid ~= nil or run.legacy) then
			if
				secondary
				and run.engine == secondary.engine
				and secondary.exhaustedUntil
				and status == "exited without a report"
			then
				run.exhaustedUntil = exhaustion(root .. "/reports/" .. lane.name .. ".log", secondary, now)
				if run.exhaustedUntil then
					untilTime = math.max(untilTime, run.exhaustedUntil)
				end
			end
			lane.pid = nil
			changed = true
		end
		if lane.status ~= status then
			lane.status = status
			changed = true
			if tick then
				deps.print(lane.name .. "\t" .. status .. "\t" .. lane.report)
			end
		end
		known[lane.name] = alive
		if run.resource and alive then
			resource[lane.name] = true
		end
		if run.exhaustedUntil and status == "exited without a report" and now < deadlines[lane.name] then
			local brief = root .. "/queue/" .. lane.name .. ".txt"
			if fs.exists(brief) and fs.exists(trees .. "/" .. lane.name) then
				resumes[lane.name] = { name = lane.name, brief = brief, resource = run.resource, cap = run.cap }
			end
		end
		table.insert(listing, lane.name .. "\t" .. status .. "\t" .. lane.report)
	end
	if tick and marker and untilTime ~= previousUntil then
		Files.writeFile(marker, tostring(untilTime) .. "\n")
	end
	if tick and changed then
		saveRuns(root, runs)
	end
	if action ~= "status" then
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
			return known[name] == true or resumes[name] ~= nil or held[name] == true
		end, deps.print)
		if not tick then
			return
		end
	end
	local pending, invalid = briefs(policy, root .. "/queue", known)
	for _, brief in resumes do
		table.insert(pending, brief)
	end
	table.sort(pending, function(a: Brief, b: Brief)
		if (resumes[a.name] ~= nil) ~= (resumes[b.name] ~= nil) then
			return resumes[a.name] ~= nil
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
	local resourceBriefs: { Lanes.Pending } = {}
	for _, brief in pending do
		if not resumes[brief.name] then
			table.insert(listing, brief.name .. "\tqueued\t" .. brief.brief)
		end
		if brief.resource then
			table.insert(resourceBriefs, { name = brief.name, brief = brief.brief })
		end
	end
	if not tick then
		table.sort(listing)
		for _, line in listing do
			deps.print(line)
		end
		return
	end
	if #pending > 0 then
		local helpers = deps.helpers(trees)
		for _, brief in pending do
			if helpers[brief.name] then
				helpers[brief.name] = brief.resource
			end
		end
		for name, needsResource in helpers do
			if known[name] ~= true then
				known[name] = true
				resource[name] = needsResource
			end
		end
	end
	local selected: { [string]: boolean } = {}
	for _, brief in Lanes.selectStarts(resourceBriefs, resource, policy.slots()) do
		selected[brief.name] = true
	end
	for _, brief in pending do
		local deadline = if resumes[brief.name] then deadlines[brief.name] else nil
		local eligible = known[brief.name] ~= true and (not deadline or deps.now() < deadline)
		if eligible and (not brief.resource or selected[brief.name]) then
			local harness = deps.primary
			local executable: string? = nil
			if secondary and not deadline and deps.now() >= untilTime then
				executable = deps.executable(secondary.command or secondary.engine)
				if executable then
					harness = secondary
				end
			end
			local binary = executable
				or assert(
					deps.executable(deps.primary.command or deps.primary.engine),
					"missing primary harness " .. deps.primary.engine
				)
			local run = launch(policy, repo, trees, root, brief, harness, binary, deadline, deps)
			table.insert(runs, run)
			saveRuns(root, runs)
			fs.remove(root .. "/tick.lock/starting")
			deps.print(brief.name .. "\tstarted\t" .. run.lane.report)
		end
	end
	observeIdle(root, deps)
end

function Queue.action(argv: { string }): string
	if #argv == 3 and argv[2] == "tick" and argv[3] == "--dry-run" then
		return "preview"
	end
	assert(#argv == 2 and (argv[2] == "tick" or argv[2] == "status"), "usage: lanes tick [--dry-run] | status")
	return argv[2]
end

function Queue.run(policy: Policy, action: string, repo: string, trees: string, deps: Deps)
	local secondary = deps.secondary
	assert(deps.primary.engine:match("^[%w][%w_%.%-]*$"), "expected a primary harness name")
	if secondary then
		assert(
			secondary.engine:match("^[%w][%w_%.%-]*$") and secondary.engine ~= deps.primary.engine,
			"expected a distinct secondary harness name"
		)
	end
	assert(policy.resource:match("^[%w_]+$"), "invalid brief resource header")
	for _, seconds in policy.caps do
		assert(seconds > 0 and seconds < math.huge, "expected a positive lane cap")
	end
	local root = repo .. "/" .. policy.stateDir
	if action == "status" or action == "preview" then
		cycle(policy, repo, trees, root, action, deps)
		return
	end
	assert(action == "tick", "usage: lanes tick [--dry-run] | status")
	fs.createDirectory(root .. "/queue", { makeParents = true })
	fs.createDirectory(root .. "/reports", { makeParents = true })
	local lock = root .. "/tick.lock"
	fs.createDirectory(lock)
	local ok, problem = pcall(function()
		LandQueue.drain(root .. "/land-queue", repo, deps.land, deps.print, deps.identity)
		cycle(policy, repo, trees, root, action, deps)
	end)
	local starting = Files.readFile(lock .. "/starting")
	if starting then
		error(("check launch of %s before removing %s: %s"):format(starting, lock, tostring(problem)), 0)
	end
	fs.removeDirectory(lock)
	if not ok then
		error(problem, 0)
	end
end

export type HostConfig = {
	primary: Harness,
	secondary: Harness?,
	peers: Peers.Policy,
	landCommand: { string },
	idle: (() -> { Idle })?,
	executable: (string) -> string?,
	capture: (({ string }, process.ProcessRunOptions?) -> process.ProcessResult)?,
}

function Queue.host(config: HostConfig): Deps
	local capture: ({ string }, process.ProcessRunOptions?) -> process.ProcessResult = config.capture or process.run
	return {
		primary = config.primary,
		secondary = config.secondary,
		idle = config.idle,
		executable = config.executable,
		hygiene = hygiene,
		now = function()
			return os.time()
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
			assert(result.ok, argv[1] .. ": " .. result.stderr)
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
			assert(result.ok, result.stderr)
			return LaneProcess.parsePid(result.stdout:match("^%s*(%d+)%s*$") or "")
		end,
	}
end

return Queue
