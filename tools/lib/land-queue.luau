--!strict
local Lock = require("./land-lock")
local Outcome = require("./release-outcome")
local fs = require("@std/fs")
local Files = require("./ops-files")
local Base = require("./land-entries")
export type Request = Base.Request
export type Land = Base.Land
export type Tip = Base.Tip
export type Restack = Base.Restack
export type Born = Base.Born
export type Clean = Base.Clean
type Entry = Base.Entry
type Identity = Base.Identity
local rebaseConflict = Base.rebaseConflict
local clearLeaderFiles = Base.clearLeaderFiles
local clear = Base.clear
local queued = Base.queued
local batchOwner = Base.batchOwner
local LandQueue = {
	failed = Base.api.failed,
	conflicted = Base.api.conflicted,
	enqueuedOrLanded = Base.api.enqueuedOrLanded,
	recent = Base.api.recent,
	enqueue = Base.api.enqueue,
	held = Base.api.held,
	inspect = Base.api.inspect,
	laneState = Base.api.laneState,
	waiting = Base.api.waiting,
	withdraw = Base.api.withdraw,
	hold = Base.api.hold,
	front = Base.api.front,
}
local function snapshot(dir: string): { Entry }
	return Lock.with(dir .. "/enqueue.lock", "tick", function()
		local entries: { Entry } = {}
		for _, item in queued(dir) do
			local path = dir .. "/" .. item.id
			table.insert(entries, {
				id = item.id,
				lane = item.lane,
				sequence = item.sequence,
				running = item.running,
				hold = fs.exists(path .. ".hold"),
				front = fs.exists(path .. ".front"),
			})
		end
		return entries
	end)
end
local function outcomes(message: string): { [string]: string }
	local results: { [string]: string } = {}
	for line in message:gmatch("[^\r\n]+") do
		local landed, commit, note = line:match("^LANDED (%S+) (%x+)%s*(.-)%s*$")
		local failed, detail = line:match("^FAIL ([^:%s]+): (.*)$")
		if landed and commit and note then
			results[landed] = "LANDED " .. landed .. " " .. commit .. (if note ~= "" then " " .. note else "")
		elseif failed and detail then
			results[failed] = "FAIL " .. failed .. " " .. detail:gsub("%s+$", "")
		end
	end
	return results
end
local function drain(
	dir: string,
	repo: string,
	land: Land,
	log: (string) -> (),
	identity: Identity,
	tip: Tip?,
	restack: Restack?,
	maxBatch: number?,
	born: Born?,
	clean: Clean?,
	now: (() -> number)?
)
	local entries = snapshot(dir)
	local owner, alive = batchOwner(dir, entries, identity)
	if #entries == 0 and not owner then
		return
	end
	local results = dir .. "/results"
	local history = Files.readFile(results) or ""
	local recorded: { [string]: string } = {}
	for id, result in history:gmatch("([^\t\n]+)\t([^\n]*)\n") do
		recorded[id] = result
	end
	local function record(entry: Entry, result: string)
		local line = result:gsub("%s+", " ")
		recorded[entry.id] = line
		history ..= entry.id .. "\t" .. line .. "\n"
		Files.writeFile(results, history)
		if line:match("^LANDED ") then
			local start = tonumber(Files.readFile(dir .. "/" .. entry.id .. ".queued") or "")
			if start then
				local path = dir .. "/durations"
				local seconds = math.max(0, math.floor((now or os.time)() - start))
				local rows = { entry.lane .. "\t" .. seconds }
				for row in (Files.readFile(path) or ""):gmatch("[^\n]+") do
					if #rows == 5 then
						break
					end
					table.insert(rows, row)
				end
				Files.writeFile(path, table.concat(rows, "\n") .. "\n")
			end
		end
		log(line .. " [" .. entry.id .. "]")
	end
	local function conflictedBefore(entry: Entry): boolean
		for line in history:gmatch("[^\n]+") do
			local id, name = line:match("^([^\t]+)\tFAIL ([^ ]+) ")
			if id ~= entry.id and name == entry.lane and rebaseConflict(line) then
				return true
			end
		end
		return false
	end
	local function finish(batch: { Entry }, found: { [string]: string }, problems: { [string]: string }?)
		local conflicted: { Request } = {}
		for _, entry in batch do
			local path = dir .. "/" .. entry.id
			if not recorded[entry.id] then
				local problem = if problems then problems[entry.lane] else nil
				local interrupted = if fs.exists(path .. ".requeued")
					then "interrupted landing twice"
					elseif problem then "interrupted landing and " .. problem
					else "interrupted landing"
				record(
					entry,
					found[entry.lane]
						or ("FAIL " .. entry.lane .. " " .. interrupted .. ". Review before enqueuing again.")
				)
			end
			local result = recorded[entry.id]
			if found[entry.lane] and result and rebaseConflict(result) and not conflictedBefore(entry) then
				local reason = Files.readFile(path .. ".running")
				table.insert(conflicted, { name = entry.lane, reason = if reason == "" then nil else reason })
			end
			clear(path)
		end
		if restack then
			for _, entry in conflicted do
				restack(entry.name, entry.reason)
			end
		end
	end
	local running: { Entry } = {}
	local pending: { Entry } = {}
	for _, entry in entries do
		local path = dir .. "/" .. entry.id
		if tip and not entry.running and not recorded[entry.id] and not fs.exists(path .. ".tip") then
			local commit = tip(entry.lane)
			if commit then
				Files.writeFile(path .. ".tip", commit)
			end
		end
		table.insert(if entry.running then running else pending, entry)
	end
	if #running > 0 or alive then
		local leader = assert(owner)
		if alive then
			local found = outcomes((Files.readFile(leader .. ".log") or ""):match("^(.*)\n") or "")
			local conflicted: { Request } = {}
			Lock.with(dir .. "/enqueue.lock", "tick", function()
				for _, entry in running do
					local result = found[entry.lane]
					if result then
						local path = dir .. "/" .. entry.id
						if not recorded[entry.id] then
							record(entry, result)
						end
						if rebaseConflict(result) and not conflictedBefore(entry) then
							local reason = Files.readFile(path .. ".running")
							table.insert(
								conflicted,
								{ name = entry.lane, reason = if reason == "" then nil else reason }
							)
						end
						clear(path, path == leader)
					end
				end
				return true
			end)
			if restack then
				for _, entry in conflicted do
					restack(entry.name, entry.reason)
				end
			end
			return
		end
		local found = outcomes(Files.readFile(leader .. ".log") or "")
		local interrupted: { Entry } = {}
		local requeued: { Entry } = {}
		local problems: { [string]: string } = {}
		for _, entry in running do
			local path = dir .. "/" .. entry.id
			local open = not found[entry.lane]
				and not recorded[entry.id]
				and not fs.exists(path .. ".requeued")
				and fs.readFileToString(path .. ".running") == ""
			local problem = if open and clean then clean(entry.lane) else nil
			if problem then
				problems[entry.lane] = problem
			end
			local baseline = Files.readFile(path .. ".tip")
			local unchanged = open and not clean and tip ~= nil and baseline ~= nil and tip(entry.lane) == baseline
			local settled = if clean then open and problem == nil else unchanged
			table.insert(if settled then requeued else interrupted, entry)
		end
		finish(interrupted, found, problems)
		clearLeaderFiles(leader)
		for _, entry in requeued do
			local path = dir .. "/" .. entry.id
			clearLeaderFiles(path)
			Files.writeFile(path .. ".requeued", "")
			fs.move(path .. ".running", path .. ".txt")
			log(
				("REQUEUED %s: its landing process ended with %s [%s]"):format(
					entry.lane,
					if clean then "the lane's worktree clean" else "the lane unchanged",
					entry.id
				)
			)
		end
		table.move(pending, 1, #pending, #requeued + 1, requeued)
		pending = requeued
	elseif owner then
		clearLeaderFiles(owner)
	end
	local created: { [string]: number } = {}
	local function age(entry: Entry): number
		local found = created[entry.id]
		if not found then
			found = (if born then born(entry.lane) else nil) or math.huge
			created[entry.id] = found
		end
		return found
	end
	local function rank(entry: Entry): number
		return if entry.hold then 0 elseif entry.front then 1 else 2
	end
	if born then
		for _, entry in pending do
			age(entry)
		end
	end
	table.sort(pending, function(a: Entry, b: Entry): boolean
		if rank(a) ~= rank(b) then
			return rank(a) < rank(b)
		end
		if born and age(a) ~= age(b) then
			return age(a) < age(b)
		end
		return a.sequence < b.sequence
	end)
	local batch: { Entry } = {}
	local limit = maxBatch or math.huge
	local requests = Lock.with(dir .. "/enqueue.lock", "tick", function(): { Request }
		local alone: Entry? = nil
		local reasons: { [string]: string } = {}
		for _, entry in pending do
			local reason = Files.readFile(dir .. "/" .. entry.id .. ".txt")
			if reason ~= nil then
				reasons[entry.id] = reason
				if not recorded[entry.id] then
					if Outcome.namesFix(reason) then
						alone = entry
						break
					elseif entry.hold and not alone then
						alone = entry
					end
				end
			end
		end
		local selected: { Request } = {}
		for _, entry in pending do
			local path = dir .. "/" .. entry.id
			local reason = reasons[entry.id]
			if reason == nil then
				reason = Files.readFile(path .. ".txt")
			end
			if reason == nil then
				continue
			end
			if recorded[entry.id] then
				clear(path)
			elseif (alone == nil or alone == entry) and #batch < limit then
				fs.move(path .. ".txt", path .. ".running")
				table.insert(batch, entry)
				table.insert(selected, { name = entry.lane, reason = if reason == "" then nil else reason })
			end
		end
		return selected
	end)
	if #batch == 0 then
		return
	end
	local leader = dir .. "/" .. batch[1].id
	local started, result = pcall(land, repo, requests, leader .. ".log")
	if started and type(result) == "number" then
		assert(result > 0 and result % 1 == 0, "invalid landing PID")
		Files.writeFile(leader .. ".pid", tostring(result) .. "\n" .. (identity(result) or ""))
		return
	end
	local found = if started then outcomes(tostring(result)) else {}
	if not started then
		for _, entry in batch do
			found[entry.lane] = "FAIL " .. entry.lane .. " " .. tostring(result)
		end
	end
	finish(batch, found)
end
function LandQueue.drain(
	dir: string,
	repo: string,
	land: Land,
	log: (string) -> (),
	identity: Identity?,
	tip: Tip?,
	restack: Restack?,
	maxBatch: number?,
	born: Born?,
	clean: Clean?,
	now: (() -> number)?
)
	if fs.exists(dir) then
		Lock.with(dir .. "/drain.lock", "landing queue", function()
			drain(dir, repo, land, log, identity or function(pid)
				return (Files.processState(pid))
			end, tip, restack, maxBatch, born, clean, now)
			return true
		end)
	end
end
return LandQueue
