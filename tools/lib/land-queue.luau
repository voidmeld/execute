--!strict
local Lock = require("./land-lock")
local fs = require("@std/fs")
local Files = require("./ops-files")

local LandQueue = {}

function LandQueue.failed(dir: string): { [string]: boolean }
	local failed: { [string]: boolean } = {}
	local history = Files.readFile(dir .. "/results") or ""
	for result, lane in history:gmatch("[^\t\n]+\t(%u+) ([^ ]+) [^\n]*\n") do
		failed[assert(lane)] = result == "FAIL"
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

function LandQueue.held(dir: string): { [string]: boolean }
	local held = LandQueue.failed(dir)
	if fs.exists(dir) then
		for _, file in fs.listDirectory(dir) do
			local lane, ext = file.name:match("^%d+%-([%w][%w_%.%-]*)%.(%a+)$")
			if lane and file.type == "file" and (ext == "txt" or ext == "running") then
				held[lane] = true
			end
		end
	end
	return held
end

function LandQueue.enqueue(dir: string, lane: string, reason: string?): string
	assert(lane:match("^[%w][%w_%.%-]*$"), "invalid lane name")
	return Lock.with(dir .. "/enqueue.lock", lane, function()
		local counter = dir .. "/sequence"
		local last = Files.readFile(counter) or "0"
		local seq = assert(tonumber(last:match("^%d+$")), "invalid landing queue sequence") + 1
		local entry = ("%012d-%s.txt"):format(seq, lane)
		Files.writeFile(counter, tostring(seq))
		Files.writeFile(dir .. "/" .. entry, reason or "")
		return entry
	end)
end

type Entry = { id: string, lane: string, sequence: number, running: boolean, hold: boolean, front: boolean }
export type Request = { name: string, reason: string? }
export type Land = (repo: string, entries: { Request }, logPath: string) -> string | number
type Identity = (number) -> string?
export type Tip = (lane: string) -> string?
export type Restack = (lane: string, reason: string?) -> ()
export type Born = (lane: string) -> number?
export type Clean = (lane: string) -> string?

local function clear(path: string)
	for _, ext in { ".pid", ".log", ".running", ".txt", ".tip", ".requeued", ".hold", ".front" } do
		if fs.exists(path .. ext) then
			fs.remove(path .. ext)
		end
	end
end

local function queued(dir: string): { { id: string, lane: string, running: boolean } }
	local found: { { id: string, lane: string, running: boolean } } = {}
	if fs.exists(dir) then
		for _, file in fs.listDirectory(dir) do
			local seq, lane, ext = file.name:match("^(%d+)%-([%w][%w_%.%-]*)%.(%a+)$")
			if file.type == "file" and seq and lane and (ext == "txt" or ext == "running") then
				table.insert(found, { id = seq .. "-" .. lane, lane = lane, running = ext == "running" })
			end
		end
	end
	return found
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
		for _, file in fs.listDirectory(dir) do
			local seq, lane, ext = file.name:match("^(%d+)%-([%w][%w_%.%-]*)%.(%a+)$")
			if file.type == "file" and seq and lane and (ext == "txt" or ext == "running") then
				local id = seq .. "-" .. lane
				table.insert(entries, {
					id = id,
					lane = lane,
					sequence = assert(tonumber(seq)),
					running = ext == "running",
					hold = fs.exists(dir .. "/" .. id .. ".hold"),
					front = fs.exists(dir .. "/" .. id .. ".front"),
				})
			end
		end
		table.sort(entries, function(a: Entry, b: Entry)
			return a.sequence < b.sequence
		end)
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
	clean: Clean?
)
	local entries = snapshot(dir)
	if #entries == 0 then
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
	if #running > 0 then
		local head = running[1]
		for index = #running, 1, -1 do
			local path = dir .. "/" .. running[index].id
			if fs.exists(path .. ".pid") or fs.exists(path .. ".log") then
				head = running[index]
			end
		end
		local leader = dir .. "/" .. head.id
		local pid, started = (Files.readFile(leader .. ".pid") or ""):match("^(%d+)\n(.+)$")
		if pid and identity(assert(tonumber(pid))) == started then
			local found = outcomes((Files.readFile(leader .. ".log") or ""):match("^(.*)\n") or "")
			for _, entry in running do
				local result = found[entry.lane]
				if result and not recorded[entry.id] then
					record(entry, result)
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
		for _, entry in requeued do
			local path = dir .. "/" .. entry.id
			for _, ext in { ".pid", ".log" } do
				if fs.exists(path .. ext) then
					fs.remove(path .. ext)
				end
			end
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
	local alone: Entry? = nil
	for _, entry in pending do
		if entry.hold and not recorded[entry.id] and not alone then
			alone = entry
		end
	end
	local batch: { Entry } = {}
	local requests: { Request } = {}
	for _, entry in pending do
		local path = dir .. "/" .. entry.id
		if recorded[entry.id] then
			clear(path)
		elseif (alone == nil or alone == entry) and not (maxBatch and #batch >= maxBatch) then
			fs.move(path .. ".txt", path .. ".running")
			local reason = fs.readFileToString(path .. ".running")
			table.insert(batch, entry)
			table.insert(requests, { name = entry.lane, reason = if reason == "" then nil else reason })
		end
	end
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
	clean: Clean?
)
	if fs.exists(dir) then
		Lock.with(dir .. "/drain.lock", "landing queue", function()
			drain(dir, repo, land, log, identity or function(pid)
				return (Files.processState(pid))
			end, tip, restack, maxBatch, born, clean)
			return true
		end)
	end
end

return LandQueue
