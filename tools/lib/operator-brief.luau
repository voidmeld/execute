--!strict
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local fs = require("@std/fs")

export type Item = { text: string, move: string?, broken: boolean?, kind: string?, lane: string? }
export type Source = { name: string, read: () -> { Item } }
export type Branch = { lane: string, ahead: number, behind: number, landed: number, parent: string?, moved: boolean }
export type Host = {
	run: ({ string }, string) -> string,
	now: () -> number,
	modified: (string) -> number?,
	created: (string) -> number?,
	identity: (number) -> string?,
}
export type Lanes = {
	repo: string,
	stateDir: string,
	trees: string,
	branchPrefix: string,
	trunk: string,
	markers: string,
	quietAfter: number,
	evidence: ((string) -> string)?,
	capSeconds: (string) -> number?,
	moves: {
		continue: string,
		review: string,
		stop: string,
		retry: string,
		restack: string,
		claim: string,
		landing: string,
		finish: string,
		discard: string,
	},
}

local Brief = {}

local WIDTH = 200
local SETTLE = 120
local function clip(text: string): string
	local line = text:gsub("%s+", " ")
	return if #line > WIDTH then line:sub(1, WIDTH - 3) .. "..." else line
end

local function fill(move: string, lane: string, worker: string?): string
	local named = move:gsub("{lane}", function()
		return lane
	end)
	return (named:gsub("{worker}", function()
		return worker or "its worker"
	end))
end

local function collapse(items: { Item }): { Item }
	local groups: { [string]: { Item } } = {}
	for _, item in items do
		if item.kind and item.lane then
			local key = (if item.broken then "!" else "") .. item.kind
			groups[key] = groups[key] or {}
			table.insert(groups[key], item)
		end
	end
	local result: { Item } = {}
	for _, item in items do
		local key = if item.kind and item.lane then (if item.broken then "!" else "") .. item.kind else nil
		local group = if key then groups[key] else nil
		if not key or not group or #group == 1 then
			table.insert(result, item)
		elseif group[1] == item then
			local lanes: { string } = {}
			for _, member in group do
				table.insert(lanes, assert(member.lane))
			end
			table.insert(result, {
				text = ("%s (%d): %s"):format(assert(item.kind), #group, table.concat(lanes, ", ")),
				move = if item.move then ("%s; likewise for the other %d"):format(item.move, #group - 1) else nil,
				broken = item.broken,
			})
		end
	end
	return result
end

function Brief.compose(sources: { Source }, idle: string, limit: number): string
	local broken: { string } = {}
	local sections: { string } = {}
	local next: string? = nil
	local later: string? = nil
	for _, source in sources do
		local ok, result = pcall(source.read)
		local items: { Item } = if ok
			then collapse(result)
			else { { text = source.name .. " unknown: " .. tostring(result), broken = true } }
		table.insert(sections, source.name)
		local shown = 0
		for _, item in items do
			if item.broken then
				local move = item.move or ("repair the reader of " .. source.name)
				next = next or (item.text .. " -> " .. move)
				table.insert(broken, "  " .. clip(item.text) .. "\n    -> " .. move)
				continue
			end
			if item.move then
				later = later or (item.text .. " -> " .. item.move)
			end
			shown += 1
			if shown <= limit then
				table.insert(sections, "  " .. clip(item.text) .. (if item.move then "\n    -> " .. item.move else ""))
			end
		end
		if shown > limit then
			table.insert(sections, ("  and %d more"):format(shown - limit))
		elseif shown == 0 then
			table.insert(sections, if #items > 0 then "  see Broken" else "  none")
		end
	end
	local lines = { "Next", "  " .. (next or later or idle), "Broken" }
	if #broken == 0 then
		table.insert(lines, "  none")
	end
	table.move(broken, 1, #broken, #lines + 1, lines)
	table.move(sections, 1, #sections, #lines + 1, lines)
	return table.concat(lines, "\n")
end

local function lines(text: string): { string }
	local rows: { string } = {}
	for line in text:gmatch("[^\n]+") do
		table.insert(rows, line)
	end
	return rows
end

function Brief.branches(config: Lanes, host: Host): { Branch }
	local found: { Branch } = {}
	local commits: { [string]: { string } } = {}
	local refs = "refs/heads/" .. config.branchPrefix
	local function contains(lane: string, commit: string): boolean
		return table.find(commits[lane], commit) ~= nil
	end
	for _, line in
		lines(
			host.run(
				{ "git", "for-each-ref", "--format=%(refname) %(ahead-behind:" .. config.trunk .. ")", refs },
				config.repo
			)
		)
	do
		local ref, ahead, behind = line:match("^(%S+) (%d+) (%d+)$")
		local count = tonumber(ahead or "")
		if not ref or not count or count == 0 then
			continue
		end
		local lane = ref:sub(#refs + 1)
		local landed = 0
		for _, row in lines(host.run({ "git", "cherry", config.trunk, ref }, config.repo)) do
			if row:sub(1, 1) == "-" then
				landed += 1
			end
		end
		commits[lane] = lines(host.run({ "git", "rev-list", config.trunk .. ".." .. ref }, config.repo))
		table.insert(found, {
			lane = lane,
			ahead = count,
			behind = assert(tonumber(behind)),
			landed = landed,
			parent = nil,
			moved = false,
		})
	end
	for _, branch in found do
		local best = 0
		for _, other in found do
			if other.lane == branch.lane then
				continue
			end
			local shared = 0
			for _, commit in commits[branch.lane] do
				if contains(other.lane, commit) then
					shared += 1
				end
			end
			local above = other.ahead > shared and branch.ahead == shared
			local twin = other.ahead == shared and branch.ahead == shared and other.lane > branch.lane
			local bothMoved = other.ahead > shared and branch.ahead > shared and other.lane > branch.lane
			if shared > best and not above and not twin and not bothMoved then
				best = shared
				branch.parent = other.lane
				branch.moved = other.ahead > shared
			end
		end
	end
	return found
end

local function names(directory: string): { string }
	local found: { string } = {}
	if fs.exists(directory) then
		for _, entry in fs.listDirectory(directory) do
			local name = entry.name:match("^([%w][%w_%.%-]*)%.txt$")
			if entry.type == "file" and name then
				table.insert(found, name)
			end
		end
	end
	table.sort(found)
	return found
end

local function activity(tree: string, host: Host): number
	local latest = host.modified(tree .. "/.git") or 0
	local committed = host.run({ "git", "log", "-1", "--format=%ct" }, tree):match("%d+")
	latest = math.max(latest, tonumber(committed or "") or 0)
	for _, line in
		lines(host.run({ "git", "--no-optional-locks", "status", "--porcelain", "--untracked-files=all" }, tree))
	do
		latest = math.max(latest, host.modified(tree .. "/" .. line:sub(4):gsub("^.* %-> ", "")) or 0)
	end
	return latest
end

function Brief.lanes(config: Lanes, host: Host, branches: { Branch }): { Item }
	local root = config.repo .. "/" .. config.stateDir
	local held = LandQueue.held(root .. "/land-queue")
	local parked: { [string]: boolean } = {}
	for _, directory in { "queue", "hold", "next" } do
		for _, lane in names(root .. "/" .. directory) do
			parked[lane] = true
		end
	end
	local byLane: { [string]: Branch } = {}
	for _, branch in branches do
		byLane[branch.lane] = branch
	end
	local items: { Item } = {}
	local running: { [string]: boolean } = {}
	local now = host.now()
	local function describe(lane: string): string
		local branch = byLane[lane]
		if not branch then
			return lane .. ": no commits"
		end
		return ("%s: %d ahead, %d behind%s"):format(
			lane,
			branch.ahead,
			branch.behind,
			if branch.parent then ", on " .. branch.parent else ""
		)
	end
	local function add(lane: string, text: string, move: string?, broken: boolean?, kind: string?)
		local body = Files.readFile(root .. "/" .. config.markers .. "/" .. lane .. ".txt") or ""
		local worker = ("\n" .. body):match("\n[Hh]elper: *([^\r\n]+)")
		table.insert(items, {
			text = text,
			move = if move then fill(move, lane, worker) else nil,
			broken = broken,
			kind = kind,
			lane = lane,
		})
	end
	for _, lane in names(root .. "/" .. config.markers) do
		running[lane] = true
		local brief = root .. "/" .. config.markers .. "/" .. lane .. ".txt"
		local tree = config.trees .. "/" .. lane
		local report = root .. "/reports/" .. lane .. ".txt"
		local started = host.created(tree) or 0
		local evidence = if config.evidence then host.modified(config.evidence(lane)) else nil
		local active = if fs.exists(tree) then math.max(activity(tree, host), evidence or 0) else 0
		local quiet = now - math.max(active, started)
		local reportedAt = if LaneProcess.reported(report) then host.modified(report) or 0 else 0
		if reportedAt > 0 and reportedAt >= math.max(started, active - SETTLE) then
			local state = if held[lane] then ", in the landing queue" else ", reported"
			local move = if byLane[lane] then config.moves.review else config.moves.finish
			add(lane, describe(lane) .. state, if held[lane] then nil else move)
		elseif not fs.exists(tree) then
			add(lane, lane .. ": no worktree", config.moves.continue, true, "no worktree")
		else
			local cap = config.capSeconds((Files.readFile(brief) or ""):match("\ncap: *(%S+)") or "")
			local text = ("%s, %dm in, quiet %dm"):format(describe(lane), (now - started) // 60, quiet // 60)
			if cap and now - started > cap then
				add(lane, text .. ", over its cap", config.moves.stop, true, "over its cap")
			elseif quiet > config.quietAfter then
				add(lane, text, config.moves.continue, true, "quiet")
			else
				add(lane, text)
			end
		end
	end
	for _, branch in branches do
		local lane = branch.lane
		if branch.landed == branch.ahead and not running[lane] then
			local text = ("%s: all %d commits are on %s"):format(lane, branch.ahead, config.trunk)
			add(lane, text, config.moves.discard, true, "nothing left to land")
			continue
		elseif branch.landed > 0 then
			add(
				lane,
				("%s, %d of them already on %s"):format(describe(lane), branch.landed, config.trunk),
				config.moves.restack,
				true,
				"restack"
			)
		elseif branch.moved then
			add(lane, ("%s, which has moved"):format(describe(lane)), config.moves.restack, true, "restack")
		elseif branch.parent then
			local text = ("%s: stacked on lane %s, not on %s"):format(lane, branch.parent, config.trunk)
			add(lane, text, config.moves.restack, false, "stacked")
		end
		if running[lane] or held[lane] then
			continue
		elseif parked[lane] then
			add(lane, describe(lane) .. ", held brief")
		elseif LaneProcess.reported(root .. "/reports/" .. lane .. ".txt") then
			add(lane, describe(lane) .. ", reported", config.moves.review)
		else
			add(lane, describe(lane) .. ", no brief or report", config.moves.claim, true, "no brief or report")
		end
	end
	return items
end

function Brief.landings(config: Lanes, host: Host, branches: { Branch }): { Item }
	local directory = config.repo .. "/" .. config.stateDir .. "/land-queue"
	local items: { Item } = {}
	if fs.exists(directory) then
		local queued: { string } = {}
		for _, entry in fs.listDirectory(directory) do
			if
				entry.type == "file"
				and (entry.name:match("^%d+%-.+%.txt$") or entry.name:match("^%d+%-.+%.running$"))
			then
				table.insert(queued, entry.name)
			end
		end
		table.sort(queued)
		for _, name in queued do
			local base, lane, kind = name:match("^((%d+%-.+))%.(%a+)$")
			lane = assert(base):match("^%d+%-(.+)$")
			if kind == "txt" then
				table.insert(items, { text = assert(lane) .. ": waits to land" })
				continue
			end
			local owner = Files.readFile(directory .. "/" .. base .. ".pid")
			local pid = tonumber((owner or ""):match("%d+") or "")
			local alive = pid ~= nil and host.identity(pid) ~= nil
			table.insert(items, {
				text = assert(lane) .. (if alive then ": landing now" else ": its landing process is gone"),
				move = if alive then nil else fill(config.moves.landing, assert(lane)),
				broken = not alive,
			})
		end
	end
	local detail: { [string]: string } = {}
	for line in (Files.readFile(directory .. "/results") or ""):gmatch("[^\n]+") do
		local result, lane, rest = line:match("^[^\t]+\t(%u+) (%S+) (.*)$")
		if lane then
			detail[lane] = if result == "FAIL" then rest or "" else ""
		end
	end
	for _, branch in branches do
		local problem = detail[branch.lane]
		if problem and problem ~= "" then
			table.insert(items, {
				text = branch.lane .. ": landing failed: " .. problem,
				move = fill(config.moves.retry, branch.lane),
				kind = "landing failed",
				lane = branch.lane,
				broken = true,
			})
		end
	end
	return items
end

return Brief
