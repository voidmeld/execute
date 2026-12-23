--!strict
local Lock = require("./land-lock")
local Outcome = require("./release-outcome")
local fs = require("@std/fs")
local Files = require("./ops-files")

local LandQueue = {}

type History = { failed: { [string]: string }, landed: { [string]: boolean } }

local function history(dir: string): History
	local failed, landed = {}, {}
	for line in (Files.readFile(dir .. "/results") or ""):gmatch("[^\n]+") do
		local result, lane, detail = line:match("^[^\t]+\t(%u+) (%S+) (.*)$")
		if lane then
			failed[lane] = if result == "FAIL" then detail else nil
			if result == "LANDED" then
				landed[lane] = true
			end
		end
	end
	return { failed = failed, landed = landed }
end

function LandQueue.failed(dir: string): { [string]: boolean }
	local states = history(dir)
	local failed: { [string]: boolean } = {}
	for lane in states.landed do
		failed[lane] = false
	end
	for lane in states.failed do
		failed[lane] = true
	end
	return failed
end

local function rebaseConflict(result: string): boolean
	local lower = result:lower()
	return lower:find("git rebase", 1, true) ~= nil and lower:find("could not apply", 1, true) ~= nil
end

function LandQueue.conflicted(history: string, lane: string): boolean
	for line in history:gmatch("[^\n]+") do
		local name = line:match("\tFAIL ([^ ]+) ")
		if name == lane and rebaseConflict(line) then
			return true
		end
	end
	return false
end

type Entry = { id: string, lane: string, sequence: number, running: boolean, hold: boolean, front: boolean }
export type Request = { name: string, reason: string? }
export type Land = (repo: string, entries: { Request }, logPath: string) -> string | number
type Identity = (number) -> string?
export type Tip = (lane: string) -> string?
export type Restack = (lane: string, reason: string?) -> ()
export type Born = (lane: string) -> number?
export type Clean = (lane: string) -> string?

local LEADER_EXTENSIONS = table.freeze({ ".pid", ".log" })
local ENTRY_EXTENSIONS = table.freeze({ ".running", ".txt", ".tip", ".requeued", ".queued", ".hold", ".front" })

local function clearLeaderFiles(path: string)
	for _, ext in LEADER_EXTENSIONS do
		if fs.exists(path .. ext) then
			fs.remove(path .. ext)
		end
	end
end

local function clear(path: string, keepLeader: boolean?)
	if not keepLeader then
		clearLeaderFiles(path)
	end
	for _, ext in ENTRY_EXTENSIONS do
		if fs.exists(path .. ext) then
			fs.remove(path .. ext)
		end
	end
end

type Queued = { id: string, lane: string, sequence: number, running: boolean }

local function queued(dir: string): { Queued }
	local entries: { Queued } = {}
	if fs.exists(dir) then
		for _, file in fs.listDirectory(dir) do
			local seq, lane, ext = file.name:match("^(%d+)%-([%w][%w_%.%-]*)%.(%a+)$")
			if file.type == "file" and seq and lane and (ext == "txt" or ext == "running") then
				table.insert(entries, {
					id = seq .. "-" .. lane,
					lane = lane,
					sequence = assert(tonumber(seq)),
					running = ext == "running",
				})
			end
		end
	end
	table.sort(entries, function(a: Queued, b: Queued)
		return a.sequence < b.sequence
	end)
	return entries
end

function LandQueue.enqueuedOrLanded(dir: string): { [string]: string }
	local resolved: { [string]: string } = {}
	for _, item in queued(dir) do
		resolved[item.lane] = "queued"
	end
	for name in history(dir).landed do
		resolved[name] = "landed"
	end
	return resolved
end

function LandQueue.recent(dir: string): { string }
	local lines = {}
	for row in (Files.readFile(dir .. "/durations") or ""):gmatch("[^\n]+") do
		local name, value = row:match("^(%S+)\t(%d+)$")
		if name and value then
			local seconds = assert(tonumber(value))
			local warning = if #lines == 0 and seconds > 3600 then " — fix landing first" else ""
			table.insert(lines, ("%s queued to landed: %.1f min%s"):format(name, seconds / 60, warning))
			if #lines == 5 then
				break
			end
		end
	end
	return lines
end

function LandQueue.enqueue(dir: string, lane: string, reason: string?, now: (() -> number)?): string
	assert(lane:match("^[%w][%w_%.%-]*$"), "invalid lane name")
	return Lock.with(dir .. "/enqueue.lock", lane, function()
		local waiting: { string } = {}
		for _, item in queued(dir) do
			if item.lane == lane then
				assert(not item.running, lane .. " is landing now; wait until its batch is decided")
				table.insert(waiting, item.id .. ".txt")
			end
		end
		for _, entry in waiting do
			Files.writeFile(dir .. "/" .. entry, reason or "")
		end
		if #waiting > 0 then
			return waiting[1]
		end
		local counter = dir .. "/sequence"
		local last = Files.readFile(counter) or "0"
		local seq = assert(tonumber(last:match("^%d+$")), "invalid landing queue sequence") + 1
		local entry = ("%012d-%s.txt"):format(seq, lane)
		Files.writeFile(counter, tostring(seq))
		Files.writeFile(dir .. "/" .. entry:gsub("%.txt$", ".queued"), tostring((now or os.time)()))
		Files.writeFile(dir .. "/" .. entry, reason or "")
		return entry
	end)
end

function LandQueue.held(dir: string): { [string]: boolean }
	local held = LandQueue.failed(dir)
	for _, entry in queued(dir) do
		held[entry.lane] = true
	end
	return held
end

type PidFile = { id: string, sequence: number }

local function pidFiles(dir: string): { PidFile }
	local files: { PidFile } = {}
	if fs.exists(dir) then
		for _, file in fs.listDirectory(dir) do
			local seq, lane = file.name:match("^(%d+)%-([%w][%w_%.%-]*)%.pid$")
			if file.type == "file" and seq and lane then
				table.insert(files, {
					id = seq .. "-" .. lane,
					sequence = assert(tonumber(seq)),
				})
			end
		end
	end
	table.sort(files, function(a: PidFile, b: PidFile)
		return a.sequence < b.sequence
	end)
	return files
end

local function pidAlive(path: string, identity: Identity): boolean
	local owner = Files.readFile(path .. ".pid")
	local pid, started = (owner or ""):match("^(%d+)\n(.+)$")
	return pid ~= nil and identity(assert(tonumber(pid))) == started
end

local function batchOwner(dir: string, entries: { read [number]: Queued }, identity: Identity): (string?, boolean)
	local pids = pidFiles(dir)
	for _, item in pids do
		local path = dir .. "/" .. item.id
		if pidAlive(path, identity) then
			return path, true
		end
	end
	local first: string? = nil
	for _, entry in entries do
		if entry.running then
			local path = dir .. "/" .. entry.id
			first = first or path
			if fs.exists(path .. ".pid") or fs.exists(path .. ".log") then
				return path, pidAlive(path, identity)
			end
		end
	end
	if #pids > 0 then
		return dir .. "/" .. pids[#pids].id, false
	end
	return first, false
end

function LandQueue.inspect(dir: string, identity: Identity)
	local entries = queued(dir)
	local _, alive = batchOwner(dir, entries, identity)
	return { entries = entries, alive = alive, failed = history(dir).failed }
end

function LandQueue.laneState(dir: string, lane: string)
	local waiting, running = false, false
	for _, entry in queued(dir) do
		if entry.lane == lane then
			if entry.running then
				running = true
			else
				waiting = true
			end
		end
	end
	return { waiting = waiting, running = running, landed = history(dir).landed[lane] == true }
end

function LandQueue.waiting(dir: string): number
	local count = 0
	for _, entry in queued(dir) do
		if not entry.running then
			count += 1
		end
	end
	return count
end

local function mark(dir: string, lane: string, ext: string): string
	assert(lane:match("^[%w][%w_%.%-]*$"), "invalid lane name")
	return Lock.with(dir .. "/enqueue.lock", lane, function()
		for _, entry in queued(dir) do
			if entry.lane == lane then
				Files.writeFile(dir .. "/" .. entry.id .. ext, "")
				return entry.id
			end
		end
		error(lane .. " is not in the landing queue", 0)
	end)
end

function LandQueue.withdraw(dir: string, lane: string): string?
	assert(lane:match("^[%w][%w_%.%-]*$"), "invalid lane name")
	if not fs.exists(dir) then
		return nil
	end
	return Lock.with(dir .. "/enqueue.lock", lane, function(): string?
		local reason: string? = nil
		for _, entry in queued(dir) do
			if entry.lane == lane then
				assert(not entry.running, lane .. " is landing now; wait until its batch is decided")
				reason = fs.readFileToString(dir .. "/" .. entry.id .. ".txt")
				clear(dir .. "/" .. entry.id)
			end
		end
		return reason
	end)
end

function LandQueue.hold(dir: string, lane: string): string
	return mark(dir, lane, ".hold")
end

function LandQueue.front(dir: string, lane: string): string
	return mark(dir, lane, ".front")
end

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
