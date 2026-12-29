--!strict
local Lock = require("./land-lock")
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
export type Entry = { id: string, lane: string, sequence: number, running: boolean, hold: boolean, front: boolean }
export type Request = { name: string, reason: string? }
export type Land = (repo: string, entries: { Request }, logPath: string) -> string | number
export type Identity = (number) -> string?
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
				table.insert(files, { id = seq .. "-" .. lane, sequence = assert(tonumber(seq)) })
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

local api = LandQueue

return {
	history = history,
	rebaseConflict = rebaseConflict,
	clearLeaderFiles = clearLeaderFiles,
	clear = clear,
	queued = queued,
	batchOwner = batchOwner,
	api = api,
}
