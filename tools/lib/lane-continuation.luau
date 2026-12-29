--!strict
local Ops = require("./ops-util")
local fs = require("@std/fs")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local Objectives = require("./lane-objectives")
local Rules = require("./lane-rules")
type Policy = Rules.Policy
type Deps = Rules.Deps
type Run = Rules.Run
local Briefs = require("./lane-briefs")
local Runs = require("./lane-runs")
local Owners = require("./lane-owners")
local function requestContinuation(
	policy: Policy,
	repo: string,
	trees: string,
	root: string,
	name: string,
	note: string,
	deps: Deps
)
	assert(name:match(Ops.LANE_NAME), "invalid lane name")
	assert(note:find("%S") and not note:find("%c"), "supply a one-line operator note")
	local runs = Runs.readRuns(root, policy.legacyHarness or deps.primary.engine)
	local latest: Run? = nil
	for _, run in runs do
		if run.lane.name == name then
			latest = run
		end
	end
	local brief = root .. "/queue/" .. name .. ".txt"
	local markers = Owners.markerDirectory(policy, root)
	local marker = if markers and Owners.marked(markers, name) then markers .. "/" .. name .. ".txt" else nil
	local report = root .. "/reports/" .. name .. ".txt"
	assert(LaneProcess.reported(report) and fs.metadata(report).size > 0, "lane has no report")
	if not latest then
		local parsed, problem = Briefs.parseBrief(policy, name, marker or brief, function()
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
		Runs.saveRuns(root, runs)
		local saved = Runs.readRuns(root, policy.legacyHarness or deps.primary.engine)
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
local function relane(policy: Policy, repo: string, trees: string, root: string, name: string, deps: Deps): string
	local rule = assert(policy.relane, "relane not configured")
	assert(name:match(Ops.LANE_NAME), "invalid lane name")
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
	local fresh = Rules.api.relaneName(name)
	for _, directory in { "queue", claimed, rule.landing, rule.hold } do
		assert(
			not fs.exists(root .. "/" .. directory .. "/" .. fresh .. ".txt"),
			fresh .. " already exists in " .. directory
		)
	end
	local parked = root .. "/" .. rule.hold .. "/" .. name .. ".txt"
	assert(not fs.exists(parked), name .. " is already held at " .. parked)
	assert(deps.helpers(trees)[name] == nil, name .. " has a live helper")
	for _, run in Runs.readRuns(root, policy.legacyHarness or deps.primary.engine) do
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
return { requestContinuation = requestContinuation, restackAfterConflict = restackAfterConflict, relane = relane }
