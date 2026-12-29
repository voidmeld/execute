--!strict
local Ops = require("./ops-util")
local fs = require("@std/fs")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local Objectives = require("./lane-objectives")
local Reports = require("./lane-reports")
local Rules = require("./lane-rules")
local State = require("./lane-state")
type Harness = Rules.Harness
type Context = Rules.Context
type Exhaustion = Rules.Exhaustion
type Brief = Rules.Brief
type Run = Rules.Run
local Briefs = require("./lane-briefs")
local Runs = require("./lane-runs")
local Owners = require("./lane-owners")
local function resumeClaims(lanes: Context, runs: { Run })
	local policy, trees, root, deps = lanes.policy, lanes.trees, lanes.root, lanes.deps
	local markers = Owners.markerDirectory(lanes)
	local boot = if deps.bootTime then deps.bootTime() else nil
	local modified = deps.modified
	if not policy.owners or not policy.owners.nativeClaims or not markers or not boot or not modified then
		return
	end
	local held = LandQueue.held(root .. "/land-queue")
	local live: { [string]: boolean }? = nil
	for _, name in State.names(markers, Ops.LANE_NAME) do
		local marker = markers .. "/" .. name .. ".txt"
		local claimed = modified(marker)
		if not claimed or claimed >= boot then
			continue
		end
		local report = root .. "/reports/" .. name .. ".txt"
		local brief = root .. "/queue/" .. name .. ".txt"
		if fs.exists(brief) or fs.exists(report) or held[name] ~= nil or not fs.exists(trees .. "/" .. name) then
			continue
		end
		local running = false
		for _, run in runs do
			running = running or (run.lane.name == name and Runs.live(run, deps))
		end
		live = live or deps.helpers(trees)
		if running or assert(live)[name] ~= nil then
			continue
		end
		local parsed, problem = Briefs.parseBrief(lanes, name, marker, true)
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
		Runs.saveRuns(root, runs)
		deps.print(
			("RESUMING %s: claimed before the host restarted and has no live worker or report; continuing in place with its %s cap"):format(
				name,
				Rules.span(parsed.cap)
			)
		)
	end
end
type Flags = { [string]: boolean }
type Snapshot = {
	tick: boolean,
	solo: boolean,
	runs: { Run },
	latest: { [string]: Run },
	deadlines: { [string]: number },
	known: Flags,
	resource: Flags,
	light: Flags,
	resumes: { [string]: Brief },
	secondaries: { Harness },
	exhausted: { [string]: Exhaustion },
	now: number,
	listing: { string },
	helpers: () -> Flags,
	doing: string?,
}
local function observe(lanes: Context, action: string, claim: string?): Snapshot?
	local policy, repo, trees, root, deps = lanes.policy, lanes.repo, lanes.trees, lanes.root, lanes.deps
	local tick = action == "tick"
	local mode = Rules.api.dispatchMode(root, policy.defaultMode)
	local solo = mode == "solo" or mode == "hands"
	local runs = Runs.readRuns(lanes)
	if tick then
		resumeClaims(lanes, runs)
		Runs.pruneContinuations(lanes, runs)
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
	local secondaries = Rules.api.secondaries(deps)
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
		local alive = Runs.live(run, deps)
		local cli = byEngine[run.engine]
		local lastMessage = if cli and cli.engine == "codex" then Reports.lastMessagePath(lane.report) else nil
		local hasReport = (not alive or (cli ~= nil and not cli.reportOnStdout))
			and LaneProcess.reported(lane.report)
			and fs.metadata(lane.report).size > 0
		local incomplete = lastMessage ~= nil
			and hasReport
			and Reports.summaryProblem(Files.readFile(lane.report)) ~= nil
		local status = Rules.api.classify(
			{ startedAt = deadlines[lane.name] - run.cap, alive = alive, reported = hasReport and not incomplete },
			now,
			run.cap
		)
		if tick and alive and lane.pid and status == "reported" and policy.reportedIdleSeconds then
			Runs.reapReported(lanes, run, policy.reportedIdleSeconds)
			alive = Runs.live(run, deps)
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
				run.exhaustedUntil = Runs.exhaustion(root .. "/reports/" .. lane.name .. ".log", cli, now)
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
					and Runs.startupDeath(root .. "/reports/" .. lane.name .. ".log", lane.startedAt)
			)
		if (run.requested and not alive and not fs.exists(lane.report)) or (retry and now < deadlines[lane.name]) then
			local brief = root .. "/queue/" .. lane.name .. ".txt"
			if fs.exists(brief) and fs.exists(trees .. "/" .. lane.name) then
				local parsed = Briefs.parseBrief(lanes, lane.name, brief, true)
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
		Runs.saveRuns(root, runs)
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
			return nil
		end
		if policy.objectives then
			Objectives.promote(root .. "/next", root .. "/queue", function(name)
				return held[name] ~= nil
			end, function(name)
				return known[name] ~= nil or fs.exists(trees .. "/" .. name)
			end, deps.print)
		end
	end
	local doing = Owners.markerDirectory(lanes)
	if policy.owners and policy.owners.nativeClaims and doing then
		for _, name in State.names(doing, ".") do
			if known[name] ~= true then
				local file = doing .. "/" .. name .. ".txt"
				local body = fs.readFileToString(file)
				local heavy = body:match("^" .. policy.resource .. ":%s*yes%s") ~= nil
				known[name] = true
				if heavy then
					resource[name] = true
				else
					light[name] = true
				end
				table.insert(listing, name .. "\trunning natively\t" .. file)
			end
		end
	end
	return {
		tick = tick,
		solo = solo,
		runs = runs,
		latest = latest,
		deadlines = deadlines,
		known = known,
		resource = resource,
		light = light,
		resumes = resumes,
		secondaries = secondaries,
		exhausted = exhausted,
		now = now,
		listing = listing,
		helpers = helpers,
		doing = doing,
	}
end
return { observe = observe }
