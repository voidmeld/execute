--!strict
local fs = require("@std/fs")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local Rules = require("./lane-rules")
type Harness = Rules.Harness
type Policy = Rules.Policy
type ResourceProcess = Rules.ResourceProcess
type Deps = Rules.Deps
type Brief = Rules.Brief
local Briefs = require("./lane-briefs")
local Runs = require("./lane-runs")
local Owners = require("./lane-owners")
local Observe = require("./lane-observe")
local Capacity = require("./lane-capacity")
local function cycle(
	policy: Policy,
	repo: string,
	trees: string,
	root: string,
	action: string,
	deps: Deps,
	claim: string?
)
	local state = Observe.observe(policy, repo, trees, root, action, deps, claim)
	if not state then
		return
	end
	local resource = state.resource
	local light = state.light
	local now = state.now
	local queued, invalid = Briefs.briefs(policy, root .. "/queue", state.known, state.anchors, repo, deps)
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
		elseif state.tick or claim then
			deps.print("HELD " .. name .. ": " .. reason)
		else
			table.insert(state.listing, name .. "\theld\t" .. brief.brief)
		end
	end
	if policy.premise and state.doing and fs.exists(state.doing) then
		for _, entry in fs.listDirectory(state.doing) do
			if entry.type == "file" and entry.name:match("%.txt$") then
				local problem =
					Briefs.premise(policy, repo, fs.readFileToString(state.doing .. "/" .. entry.name), true, deps)
				if problem then
					table.insert(
						invalid,
						("INVALID %s/%s: %s"):format(state.doing:match("[^/]+$") or "", entry.name, problem)
					)
				end
			end
		end
		table.sort(invalid)
	end
	for _, brief in state.resumes do
		table.insert(pending, brief)
	end
	table.sort(pending, function(a: Brief, b: Brief)
		local left, right = a.rank or math.huge, b.rank or math.huge
		if left ~= right then
			return left < right
		end
		local first = state.resumes[a.name] ~= nil or continuing[a.name] == true
		if first ~= (state.resumes[b.name] ~= nil or continuing[b.name] == true) then
			return first
		end
		return a.name < b.name
	end)
	if state.tick then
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
		table.move(invalid, 1, #invalid, #state.listing + 1, state.listing)
	end
	local unfinished = Capacity.blockers(policy, root, deps)
	if not state.tick and not claim then
		for _, line in unfinished do
			deps.print("BLOCKED " .. line)
		end
		for _, line in LandQueue.recent(root .. "/land-queue") do
			deps.print(line)
		end
	end
	for _, brief in pending do
		if continuing[brief.name] then
			table.insert(state.listing, brief.name .. "\tcontinuation queued\t" .. brief.brief)
		elseif not state.resumes[brief.name] then
			table.insert(state.listing, brief.name .. "\tqueued\t" .. brief.brief)
		end
	end
	local secondary: Harness? = nil
	local binary: string? = nil
	local unavailable: { string } = {}
	for _, harness in state.secondaries do
		local untilTime = state.exhausted[harness.engine].untilTime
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
		elseif #state.secondaries == 0 then "no secondary harness"
		else table.concat(unavailable, "; ")
	if not state.tick and not claim then
		if state.solo then
			table.insert(state.listing, "SOLO: claim eligible briefs directly")
		elseif reason and #pending > 0 then
			table.insert(state.listing, Runs.waitingLine(deps.primary, reason, {}))
		end
		local paused: { [string]: number } = {}
		for _, pause in Owners.readPauses(root) do
			paused[pause.lane] = (paused[pause.lane] or 0) + 1
		end
		for name, count in paused do
			table.insert(state.listing, ("%s\tpaused for a landing\t%d stopped"):format(name, count))
		end
		if fs.exists(root .. "/next") then
			for _, entry in fs.listDirectory(root .. "/next") do
				local lane = entry.name:match("^(.*)%.txt$")
				if lane and entry.type == "file" then
					table.insert(state.listing, lane .. "\tfollow-up\t" .. root .. "/next/" .. entry.name)
				end
			end
		end
		table.sort(state.listing)
		for _, line in state.listing do
			deps.print(line)
		end
		return
	end
	if #pending > 0 then
		local workers = table.clone(state.helpers())
		for _, brief in pending do
			if workers[brief.name] then
				workers[brief.name] = brief.resource
			end
		end
		for name, needsResource in workers do
			if state.known[name] ~= true then
				state.known[name] = true
				resource[name] = needsResource
				light[name] = not needsResource
			end
		end
	end
	local markers = Owners.markerDirectory(policy, root)
	local holding = Owners.closeOrphans(policy, trees, function(name)
		return state.known[name] == true or state.helpers()[name] ~= nil or Owners.marked(markers, name)
	end, deps, claim ~= nil)
	for name in holding do
		resource[name] = true
	end
	local selected: { [string]: boolean } = {}
	local helperSlots = if not state.solo and policy.helperSlots then policy.helperSlots(root) else nil
	assert(
		not helperSlots or (helperSlots >= 0 and helperSlots % 1 == 0),
		"expected a nonnegative whole number of helper slots"
	)
	local rule = policy.landingPause
	local yields = rule ~= nil and not state.solo and LandQueue.inspect(root .. "/land-queue", deps.identity).alive
	local helperLimit = math.min(helperSlots or math.huge, if rule and yields then rule.keep else math.huge)
	local helpersRemaining = helperLimit
	for _, active in state.known do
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
	local busy: string? = if #pending > 0 and not state.solo then Capacity.pressure(policy, repo, root, deps) else nil
	for _, brief in pending do
		local name = brief.name
		if
			(claim and name ~= claim and (state.solo or not (continuing[name] or state.resumes[name])))
			or state.known[name] == true
			or (if brief.resource then resource[name] else light[name]) ~= nil
		then
			continue
		end
		local fresh = not continuing[name] and not state.resumes[name]
		if not state.solo and fresh and unfinished[1] and not Capacity.urgent(brief.brief) then
			deps.print("HELD " .. name .. ": " .. unfinished[1])
			continue
		end
		if busy or (not state.solo and now - last < interval) then
			deps.print(("HELD %s: %s"):format(name, busy or "helper start interval"))
			continue
		end
		if holdForHelpers(name) then
			continue
		end
		if not brief.resource then
			if available <= 0 then
				deps.print("HELD " .. name .. ": " .. Capacity.slotHolders(lightHolders))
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
			deps.print("HELD " .. brief.name .. ": " .. Capacity.slotHolders(resourceHolders))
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
		assert(selected[claim] and state.known[claim] ~= true, "native claim unavailable: " .. claim)
		local directory = assert(state.doing)
		local tree = trees .. "/" .. claim
		assert(not fs.exists(tree), "worktree path already exists: " .. tree)
		local add = { "git", "worktree", "add", "-b", policy.branchPrefix .. claim, "--", tree, policy.main }
		deps.run(if policy.worktreeCommand then policy.worktreeCommand(add) else add, repo)
		fs.createDirectory(directory, { makeParents = true })
		local claimed = directory .. "/" .. claim .. ".txt"
		fs.move(root .. "/queue/" .. claim .. ".txt", claimed)
		Files.writeFile(claimed, fs.readFileToString(claimed))
		if not state.solo then
			Files.writeFile(root .. "/last-start", tostring(deps.now()))
		end
		return
	end
	local waiting: { string } = {}
	local started: { [string]: boolean } = {}
	for _, brief in pending do
		local deadline = if state.resumes[brief.name] then state.deadlines[brief.name] else nil
		if continuing[brief.name] or (deadline and state.latest[brief.name].requested) then
			deadline = deps.now() + brief.cap
		end
		local eligible = state.known[brief.name] ~= true and (not deadline or deps.now() < deadline)
		if eligible and selected[brief.name] then
			if state.solo then
				deps.print("SOLO " .. brief.name .. ": claim directly")
			elseif secondary and binary then
				local run = Runs.launch(policy, repo, trees, root, brief, secondary, binary, deadline, deps)
				table.insert(state.runs, run)
				Runs.saveRuns(root, state.runs)
				fs.remove(root .. "/tick.lock/starting")
				Files.writeFile(root .. "/last-start", tostring(deps.now()))
				started[brief.name] = true
				deps.print(brief.name .. "\tstarted\t" .. run.lane.report)
			else
				local model = Rules.api.model(deps.primary.models, brief.model)
				table.insert(waiting, ("%s (%s%s)"):format(brief.name, model, if deadline then ", in place" else ""))
			end
		end
	end
	if reason and #waiting > 0 then
		deps.print(Runs.waitingLine(deps.primary, reason, waiting))
	end
	local stall = policy.stall
	local waitingLimit = if stall then stall.waiting else nil
	if waitingLimit then
		local modified = assert(deps.modified, "supply a modified function to report stalled briefs")
		for _, brief in pending do
			local since = if started[brief.name] or state.known[brief.name] then nil else modified(brief.brief)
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
	Runs.observeIdle(root, deps)
end
return { cycle = cycle }
