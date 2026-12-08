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

type Entry = { id: string, lane: string, sequence: number, running: boolean }
export type Request = { name: string, reason: string? }
export type Land = (repo: string, entries: { Request }, logPath: string) -> string | number
type Identity = (number) -> string?
export type Tip = (lane: string) -> string?
export type Restack = (lane: string) -> ()

local function clear(path: string)
	for _, ext in { ".pid", ".log", ".running", ".txt", ".tip", ".requeued" } do
		if fs.exists(path .. ext) then
			fs.remove(path .. ext)
		end
	end
end

local function snapshot(dir: string): { Entry }
	return Lock.with(dir .. "/enqueue.lock", "tick", function()
		local entries: { Entry } = {}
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
	maxBatch: number?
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
	local function finish(batch: { Entry }, found: { [string]: string })
		local conflicted: { string } = {}
		for _, entry in batch do
			local path = dir .. "/" .. entry.id
			if not recorded[entry.id] then
				local interrupted = if fs.exists(path .. ".requeued")
					then "interrupted landing twice"
					else "interrupted landing"
				record(
					entry,
					found[entry.lane]
						or ("FAIL " .. entry.lane .. " " .. interrupted .. ". Review before enqueuing again.")
				)
			end
			local result = recorded[entry.id]
			if found[entry.lane] and result and rebaseConflict(result) and not conflictedBefore(entry) then
				table.insert(conflicted, entry.lane)
			end
			clear(path)
		end
		if restack then
			for _, lane in conflicted do
				restack(lane)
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
		local leader = dir .. "/" .. running[1].id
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
		for _, entry in running do
			local path = dir .. "/" .. entry.id
			local baseline = Files.readFile(path .. ".tip")
			local unchanged = tip ~= nil
				and baseline ~= nil
				and not found[entry.lane]
				and not recorded[entry.id]
				and not fs.exists(path .. ".requeued")
				and fs.readFileToString(path .. ".running") == ""
				and tip(entry.lane) == baseline
			table.insert(if unchanged then requeued else interrupted, entry)
		end
		finish(interrupted, found)
		for _, entry in requeued do
			local path = dir .. "/" .. entry.id
			for _, ext in { ".pid", ".log" } do
				if fs.exists(path .. ext) then
					fs.remove(path .. ext)
				end
			end
			Files.writeFile(path .. ".requeued", "")
			fs.move(path .. ".running", path .. ".txt")
			log(("REQUEUED %s: its landing process ended with the lane unchanged [%s]"):format(entry.lane, entry.id))
		end
		table.move(pending, 1, #pending, #requeued + 1, requeued)
		pending = requeued
	end
	local batch: { Entry } = {}
	local requests: { Request } = {}
	for _, entry in pending do
		local path = dir .. "/" .. entry.id
		if recorded[entry.id] then
			clear(path)
		elseif not (maxBatch and #batch >= maxBatch) then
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
	maxBatch: number?
)
	if fs.exists(dir) then
		Lock.with(dir .. "/drain.lock", "landing queue", function()
			drain(dir, repo, land, log, identity or function(pid)
				return (Files.processState(pid))
			end, tip, restack, maxBatch)
			return true
		end)
	end
end

return LandQueue
