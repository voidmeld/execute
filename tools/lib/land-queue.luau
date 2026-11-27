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
export type Land = (repo: string, lane: string, reason: string?) -> string

local function drain(dir: string, repo: string, land: Land, log: (string) -> ())
	if not fs.exists(dir) then
		return
	end
	local entries: { Entry } = {}
	local files = Lock.with(dir .. "/enqueue.lock", "tick", function()
		return fs.listDirectory(dir)
	end)
	for _, file in files do
		local seq, lane, ext = file.name:match("^(%d+)%-([%w][%w_%.%-]*)%.(%a+)$")
		if file.type == "file" and seq and lane and (ext == "txt" or ext == "running") then
			table.insert(
				entries,
				{ id = seq .. "-" .. lane, lane = lane, sequence = assert(tonumber(seq)), running = ext == "running" }
			)
		end
	end
	if #entries == 0 then
		return
	end
	table.sort(entries, function(a: Entry, b: Entry)
		return a.sequence < b.sequence
	end)
	local results = dir .. "/results"
	local history = Files.readFile(results) or ""
	local recorded: { [string]: boolean } = {}
	for id in history:gmatch("([^\t\n]+)\t[^\n]*\n") do
		recorded[id] = true
	end
	local last = entries[#entries]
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
	if not last.running and not recorded[last.id] and #reasons > 0 then
		Files.writeFile(dir .. "/" .. last.id .. ".txt", table.concat(reasons, "\n"))
	end
	for _, entry in entries do
		local path = dir .. "/" .. entry.id
		local active = path .. ".running"
		if not entry.running then
			fs.move(path .. ".txt", active)
		end
		if not recorded[entry.id] then
			local ok, detail = false, "interrupted landing. Review before enqueuing again."
			if not entry.running then
				ok, detail = pcall(function()
					local reason = fs.readFileToString(active)
					return land(repo, entry.lane, if entry == last and reason ~= "" then reason else nil)
				end)
			end
			local result = (if ok then "LANDED " else "FAIL ") .. entry.lane .. " " .. tostring(detail):gsub("%s+", " ")
			history ..= entry.id .. "\t" .. result .. "\n"
			Files.writeFile(results, history)
			log(result .. " [" .. entry.id .. "]")
		end
		fs.remove(active)
	end
end

function LandQueue.drain(dir: string, repo: string, land: Land, log: (string) -> ())
	if fs.exists(dir) then
		Lock.with(dir .. "/drain.lock", "landing queue", function()
			drain(dir, repo, land, log)
			return true
		end)
	end
end

return LandQueue
