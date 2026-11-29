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
		local landed, commit = line:match("^LANDED (%S+) (%x+)%s*$")
		local failed, detail = line:match("^FAIL ([^:%s]+): (.*)$")
		if landed and commit then
			results[landed] = "LANDED " .. landed .. " " .. commit
		elseif failed and detail then
			results[failed] = "FAIL " .. failed .. " " .. detail:gsub("%s+$", "")
		end
	end
	return results
end

local function drain(dir: string, repo: string, land: Land, log: (string) -> (), identity: Identity)
	local entries = snapshot(dir)
	if #entries == 0 then
		return
	end
	local results = dir .. "/results"
	local history = Files.readFile(results) or ""
	local recorded: { [string]: boolean } = {}
	for id in history:gmatch("([^\t\n]+)\t[^\n]*\n") do
		recorded[id] = true
	end
	local function finish(batch: { Entry }, found: { [string]: string })
		for _, entry in batch do
			if not recorded[entry.id] then
				recorded[entry.id] = true
				local result = (
					found[entry.lane]
					or ("FAIL " .. entry.lane .. " interrupted landing. Review before enqueuing again.")
				):gsub("%s+", " ")
				history ..= entry.id .. "\t" .. result .. "\n"
				Files.writeFile(results, history)
				log(result .. " [" .. entry.id .. "]")
			end
			local path = dir .. "/" .. entry.id
			for _, ext in { ".pid", ".log", ".running", ".txt" } do
				if fs.exists(path .. ext) then
					fs.remove(path .. ext)
				end
			end
		end
	end
	local running: { Entry } = {}
	local pending: { Entry } = {}
	for _, entry in entries do
		table.insert(if entry.running then running else pending, entry)
	end
	if #running > 0 then
		local leader = dir .. "/" .. running[1].id
		local pid, started = (Files.readFile(leader .. ".pid") or ""):match("^(%d+)\n(.+)$")
		if pid and identity(assert(tonumber(pid))) == started then
			return
		end
		finish(running, outcomes(Files.readFile(leader .. ".log") or ""))
	end
	local batch: { Entry } = {}
	local requests: { Request } = {}
	for _, entry in pending do
		local path = dir .. "/" .. entry.id
		if recorded[entry.id] then
			fs.remove(path .. ".txt")
		else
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

function LandQueue.drain(dir: string, repo: string, land: Land, log: (string) -> (), identity: Identity?)
	if fs.exists(dir) then
		Lock.with(dir .. "/drain.lock", "landing queue", function()
			drain(dir, repo, land, log, identity or function(pid)
				return (Files.processState(pid))
			end)
			return true
		end)
	end
end

return LandQueue
