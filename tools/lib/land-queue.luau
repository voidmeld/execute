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
export type Land = (repo: string, lane: string, reason: string?, logPath: string) -> string | number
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

local function batch(dir: string, entries: { Entry }, recorded: { [string]: boolean }): (number, string)
	local marker = dir .. "/batch"
	local bytes = Files.readFile(marker)
	if bytes then
		local last, reason = bytes:match("^(%d+)\n(.*)$")
		assert(last and reason, "invalid landing batch")
		return assert(tonumber(last)), reason
	end
	local reasons: { string } = {}
	local included: { [string]: boolean } = {}
	for _, entry in entries do
		if not entry.running and not recorded[entry.id] then
			for line in fs.readFileToString(dir .. "/" .. entry.id .. ".txt"):gmatch("[^\n]+") do
				if not included[line] then
					table.insert(reasons, line)
					included[line] = true
				end
			end
		end
	end
	local last = entries[#entries].sequence
	local reason = table.concat(reasons, "\n")
	Files.writeFile(marker, tostring(last) .. "\n" .. reason)
	return last, reason
end

local function observed(entry: Entry, path: string, identity: Identity): (boolean?, string?)
	local owner = Files.readFile(path .. ".pid") or ""
	local pid, started = owner:match("^(%d+)\n(.+)$")
	if pid and identity(assert(tonumber(pid))) == started then
		return nil, nil
	end
	local output = Files.readFile(path .. ".log") or ""
	local lane, commit = output:match("LANDED (%S+) (%x+)%s*$")
	if lane == entry.lane and commit then
		return true, commit
	end
	local _, last = output:find("FAIL " .. entry.lane .. ": ", 1, true)
	return false,
		if last then output:sub(last + 1):gsub("%s+$", "") else "interrupted landing. Review before enqueuing again."
end

local function drain(dir: string, repo: string, land: Land, log: (string) -> (), identity: Identity)
	local entries = snapshot(dir)
	local marker = dir .. "/batch"
	if #entries == 0 then
		if fs.exists(marker) then
			fs.remove(marker)
		end
		return
	end
	local results = dir .. "/results"
	local history = Files.readFile(results) or ""
	local recorded: { [string]: boolean } = {}
	for id in history:gmatch("([^\t\n]+)\t[^\n]*\n") do
		recorded[id] = true
	end
	local last, reason = batch(dir, entries, recorded)
	for _, entry in entries do
		if entry.sequence > last then
			break
		end
		local path = dir .. "/" .. entry.id
		local active = path .. ".running"
		if not recorded[entry.id] then
			local ok: boolean?, detail: string?
			if entry.running then
				ok, detail = observed(entry, path, identity)
			else
				fs.move(path .. ".txt", active)
				local shipped = if entry.sequence == last and reason ~= "" then reason else nil
				local started, result = pcall(land, repo, entry.lane, shipped, path .. ".log")
				if started and type(result) == "number" then
					assert(result > 0 and result % 1 == 0, "invalid landing PID")
					Files.writeFile(path .. ".pid", tostring(result) .. "\n" .. (identity(result) or ""))
					return
				end
				ok, detail = started, tostring(result)
			end
			if ok == nil then
				return
			end
			local result = (if ok then "LANDED " else "FAIL ") .. entry.lane .. " " .. assert(detail):gsub("%s+", " ")
			history ..= entry.id .. "\t" .. result .. "\n"
			Files.writeFile(results, history)
			log(result .. " [" .. entry.id .. "]")
		end
		for _, ext in { ".running", ".txt", ".pid", ".log" } do
			if fs.exists(path .. ext) then
				fs.remove(path .. ext)
			end
		end
	end
	fs.remove(marker)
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
