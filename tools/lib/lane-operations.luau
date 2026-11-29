--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Peers = require("./lane-peers")
local hygiene = require("./lane-hygiene-host")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local Lanes = require("../../extensions/luau/lanes")
local Objectives = require("./lane-objectives")
local task = require("@std/task")

export type Harness = {
	engine: string,
	command: string?,
	models: { heavy: string, light: string },
	args: (string, string, string) -> { string },
	reportOnStdout: boolean,
	exhaustedUntil: (string, number) -> number?,
}
export type Policy = {
	stateDir: string,
	resource: string,
	slots: () -> number,
	caps: Caps,
	main: string,
	branchPrefix: string,
	extraManagedRoots: { string }?,
	legacyHarness: string?,
	worktreeCommand: (({ string }) -> { string })?,
	objectives: string?,
	grace: number?,
	owners: { roots: { string }, orphanAge: number, markers: string? }?,
}
export type Caps = { minimum: number, maximum: number, open: number? }
export type Idle = { id: string, message: string }
export type ResourceProcess = { pid: number, age: number, path: string? }
local Queue = {}
local QUICK_EXIT = 600

local function span(seconds: number): string
	return if seconds % 3600 == 0 then ("%dh"):format(seconds // 3600) else ("%dm"):format(seconds // 60)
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
	light: boolean?,
}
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
	resources: (() -> { ResourceProcess })?,
	signal: ((number, string) -> boolean)?,
	wait: ((number) -> ())?,
	created: ((string) -> number?)?,
}

local function parseBrief(
	policy: Policy,
	name: string,
	path: string,
	anchors: () -> { [string]: boolean }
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
	local assignment = false
	for line in rest:gmatch("[^\n]+") do
		local limit = line:match("^cap: *(.-) *$")
		local anchor = if policy.objectives then line:match("^objective: *(.-) *$") else nil
		local position = line:match("^rank: *(%d+) *$")
		local model = line:match("^model: *(.-) *$")
		if model then
			if weight or (model ~= "heavy" and model ~= "light") then
				return nil, "use one model: heavy or model: light"
			end
			weight = model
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
		elseif line:find("%S") then
			assignment = true
		end
	end
	if not cap or not assignment then
		return nil, "supply a time cap and a helper assignment"
	end
	return {
		name = name,
		brief = path,
		resource = resource == "yes",
		cap = cap,
		objective = objective,
		rank = rank,
		light = weight == "light",
	},
		nil
end

local function briefs(
	policy: Policy,
	directory: string,
	known: { [string]: boolean },
	anchors: () -> { [string]: boolean }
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
			local brief, reason = parseBrief(policy, name, path, anchors)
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

local function exhaustion(file: string, harness: Harness, now: number): (number?, string)
	if not fs.exists(file) then
		return nil, ""
	end
	local metadata = fs.metadata(file)
	local size = metadata.size
	local length = math.min(size, 16384)
	local bytes = buffer.create(length)
	local handle = fs.open(file, "r")
	local count = fs.readIntoBuffer(handle, bytes, size - length, length)
	fs.close(handle)
	local tail = buffer.readstring(bytes, 0, count)
	local detail = ""
	for line in tail:gmatch("[^\r\n]+") do
		local trimmed = line:gsub("%c", " "):match("^%s*(.-)%s*$") or ""
		if trimmed ~= "" then
			detail = trimmed
		end
	end
	return harness.exhaustedUntil(tail, math.min(now, math.floor(metadata.modified:toSeconds()))), detail:sub(1, 200)
end

local function readOutage(file: string?): (number, string)
	local at, detail = ((if file then Files.readFile(file) else nil) or ""):match("^(%d+)\t?([^\n]*)")
	return if at then assert(tonumber(at)) else 0, detail or ""
end

local function outageLine(untilAt: number, held: number, detail: string): string
	return ("ENGINE OUTAGE until %s: holding %d queued brief%s (%s)"):format(
		os.date("%Y-%m-%d %H:%M", untilAt),
		held,
		if held == 1 then "" else "s",
		detail
	)
end

local function requeue(policy: Policy, repo: string, trees: string, run: Run, deps: Deps): boolean
	local name = run.lane.name
	local tree = trees .. "/" .. name
	local branch = "refs/heads/" .. policy.branchPrefix .. name
	local present = fs.exists(tree)
	local commits = deps.run({ "git", "rev-list", "--count", policy.main .. ".." .. branch }, repo):match("^%s*(%d+)")
	if commits ~= "0" or (present and deps.run({ "git", "-C", tree, "status", "--porcelain" }, repo) ~= "") then
		return false
	end
	if present then
		deps.run({ "git", "worktree", "remove", "--", tree }, repo)
	end
	deps.run({ "git", "update-ref", "-d", branch }, repo)
	if fs.exists(run.lane.report) and fs.metadata(run.lane.report).size == 0 then
		fs.remove(run.lane.report)
	end
	return true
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

local function closeOrphans(policy: Policy, trees: string, live: (string) -> boolean, deps: Deps): { [string]: boolean }
	local holding: { [string]: boolean } = {}
	local owners = policy.owners
	if not owners or not deps.resources then
		return holding
	end
	local roots = { trees }
	table.move(owners.roots, 1, #owners.roots, 2, roots)
	local signal = assert(deps.signal, "supply a signal function to close orphaned resources")
	local closing: { { pid: number, identity: string? } } = {}
	for _, item in deps.resources() do
		local tree, name = laneOf(item.path or "", roots)
		if not tree or not name then
			continue
		end
		local present = fs.exists(tree)
		if present and live(name) then
			holding[name] = true
		elseif item.age >= owners.orphanAge then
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
	if #closing > 0 then
		if deps.wait then
			deps.wait(10)
		end
		for _, entry in closing do
			if entry.identity and deps.identity(entry.pid) == entry.identity then
				signal(entry.pid, "KILL")
			end
		end
	end
	return holding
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
	local instruction = if brief.objective
		then Objectives.instruction(brief.objective, root .. "/next/" .. name .. ".txt", policy.resource)
		else ""
	if deadline then
		assert(fs.exists(tree), "missing worktree for continuation: " .. tree)
		assert(not fs.exists(report) or fs.metadata(report).size == 0, "report already exists: " .. report)
		input = base .. ".resume"
		Files.writeFile(
			input,
			fs.readFileToString(brief.brief)
				.. instruction
				.. "\nContinue from the commits and uncommitted work in this worktree. The original lane cap ends at "
				.. os.date("!%Y-%m-%d %H:%M:%S UTC", deadline)
				.. ".\n"
		)
	else
		assert(not fs.exists(tree), "worktree path already exists: " .. tree)
		assert(not fs.exists(report), "report already exists: " .. report)
		if instruction ~= "" then
			input = base .. ".brief"
			Files.writeFile(input, fs.readFileToString(brief.brief) .. instruction)
		end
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
		table.unpack(harness.args(tree, report, if brief.light then harness.models.light else harness.models.heavy)),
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
	local backlog: { [string]: boolean }? = nil
	local function anchors(): { [string]: boolean }
		backlog = backlog or Objectives.anchors(Files.readFile(repo .. "/" .. assert(policy.objectives)) or "")
		return assert(backlog)
	end
	local known: { [string]: boolean } = {}
	local resource: { [string]: boolean } = {}
	local resumes: { [string]: Brief } = {}
	local requeued: { [string]: boolean } = {}
	local secondary = deps.secondary
	local marker = if secondary then root .. "/" .. secondary.engine .. "-exhausted-until" else nil
	local untilTime = assert(tonumber((if marker then Files.readFile(marker) else nil) or "0"))
	local previousUntil = untilTime
	local outageFile = root .. "/" .. deps.primary.engine .. "-exhausted-until"
	local outageUntil, outageDetail = readOutage(outageFile)
	local previousOutage = outageUntil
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
			local log = root .. "/reports/" .. lane.name .. ".log"
			if
				secondary
				and run.engine == secondary.engine
				and secondary.exhaustedUntil
				and status == "exited without a report"
			then
				run.exhaustedUntil = exhaustion(log, secondary, now)
				if run.exhaustedUntil then
					untilTime = math.max(untilTime, run.exhaustedUntil)
				end
			elseif tick and run.engine == deps.primary.engine and status == "exited without a report" then
				local found, detail = exhaustion(log, deps.primary, now)
				if found then
					if found > outageUntil then
						outageUntil, outageDetail = found, detail
					end
					local ended = math.min(now, math.floor(fs.metadata(log).modified:toSeconds()))
					local quick = ended - lane.startedAt <= QUICK_EXIT
					if
						quick
						and fs.exists(root .. "/queue/" .. lane.name .. ".txt")
						and requeue(policy, repo, trees, run, deps)
					then
						requeued[lane.name] = true
						changed = true
						deps.print(lane.name .. "\trequeued after harness exhaustion\t" .. log)
						continue
					end
					run.exhaustedUntil = found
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
				local parsed = parseBrief(policy, lane.name, brief, anchors)
				resumes[lane.name] = {
					name = lane.name,
					brief = brief,
					resource = run.resource,
					cap = run.cap,
					objective = if parsed then parsed.objective else nil,
					light = if parsed then parsed.light else nil,
				}
			end
		end
		table.insert(listing, lane.name .. "\t" .. status .. "\t" .. lane.report)
	end
	if next(requeued) then
		for index = #runs, 1, -1 do
			if requeued[runs[index].lane.name] then
				table.remove(runs, index)
			end
		end
	end
	if tick and marker and untilTime ~= previousUntil then
		Files.writeFile(marker, tostring(untilTime) .. "\n")
	end
	if tick and outageUntil ~= previousOutage then
		Files.writeFile(outageFile, tostring(outageUntil) .. "\t" .. outageDetail .. "\n")
	end
	if tick and changed then
		saveRuns(root, runs)
	end
	local live: { [string]: boolean }? = nil
	local function helpers(): { [string]: boolean }
		live = live or deps.helpers(trees)
		return assert(live)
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
			if known[name] == true or resumes[name] ~= nil or held[name] == true then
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
	local pending, invalid = briefs(policy, root .. "/queue", known, anchors)
	for _, brief in resumes do
		table.insert(pending, brief)
	end
	table.sort(pending, function(a: Brief, b: Brief)
		if (resumes[a.name] ~= nil) ~= (resumes[b.name] ~= nil) then
			return resumes[a.name] ~= nil
		end
		local left, right = a.rank or math.huge, b.rank or math.huge
		if left ~= right then
			return left < right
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
		if now < outageUntil then
			table.insert(listing, outageLine(outageUntil, #pending, outageDetail))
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
			end
		end
	end
	local markers = if policy.owners and policy.owners.markers then root .. "/" .. policy.owners.markers else nil
	local holding = closeOrphans(policy, trees, function(name)
		return known[name] == true
			or helpers()[name] ~= nil
			or (markers ~= nil and fs.exists(markers .. "/" .. name .. ".txt"))
	end, deps)
	for name in holding do
		resource[name] = true
	end
	if previousOutage > 0 and now >= outageUntil then
		fs.remove(outageFile)
		deps.print("ENGINE OUTAGE over: starting queued briefs again")
	end
	local selected: { [string]: boolean } = {}
	for _, brief in Lanes.selectStarts(resourceBriefs, resource, policy.slots()) do
		selected[brief.name] = true
	end
	local held = 0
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
			if not executable and deps.now() < outageUntil then
				held += 1
				continue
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
	if held > 0 then
		deps.print(outageLine(outageUntil, held, outageDetail))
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
	local caps = policy.caps
	assert(
		caps.minimum >= 60 and caps.minimum <= caps.maximum and caps.maximum < math.huge,
		"expected lane cap bounds of at least one minute"
	)
	assert(not caps.open or (caps.open >= caps.maximum and caps.open < math.huge), "expected a finite open cap")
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
		primary = config.primary,
		secondary = config.secondary,
		idle = config.idle,
		executable = config.executable,
		resources = config.resources,
		signal = function(pid, signal)
			return capture({ "kill", "-" .. signal, tostring(pid) }).ok
		end,
		wait = function(seconds)
			task.wait(seconds)
		end,
		created = function(path)
			local ok, metadata = pcall(fs.metadata, path)
			return if ok then math.floor(metadata.created:toSeconds()) else nil
		end,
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
