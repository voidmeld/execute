--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local Load = require("./host-load")
local Scoped = require("../../extensions/luau/scoped-checks")
local Rules = require("./lane-rules")
type Policy = Rules.Policy
type LandingPause = Rules.LandingPause
type ResourceProcess = Rules.ResourceProcess
type Deps = Rules.Deps
type Closing = Rules.Closing
type Run = Rules.Run
local Runs = require("./lane-runs")
local function laneOf(path: string, roots: { string }): (string?, string?)
	for _, root in roots do
		local name = path:sub(1, #root + 1) == root .. "/" and path:sub(#root + 2):match("^([^/]+)/")
		if name then
			return root .. "/" .. name, name
		end
	end
	return nil, nil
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
	Runs.terminate(closing, deps)
	return holding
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
	local runs = Runs.readRuns(root, policy.legacyHarness or deps.primary.engine)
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
		Runs.terminate({ { pid = pid, identity = identity } }, deps)
		return nil
	end
	if not tree or not name then
		if deps.withExternalClose then
			return deps.withExternalClose(held, finish)
		end
		return ("PID %d has no open document in a lane worktree"):format(pid)
	end
	local live = marked(markerDirectory(policy, root), name) or deps.helpers(trees)[name] ~= nil
	for _, run in Runs.readRuns(root, policy.legacyHarness or deps.primary.engine) do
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
return {
	markerDirectory = markerDirectory,
	marked = marked,
	closeOrphans = closeOrphans,
	readPauses = readPauses,
	yieldToLanding = yieldToLanding,
	close = close,
}
