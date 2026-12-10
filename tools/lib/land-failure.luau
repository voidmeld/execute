--!strict
local fs = require("@std/fs")

local Failure = {}

local MAX_CASES = 4

local function caseOf(line: string): string?
	local name, status = line:match("^case (.-::.-): ([%a_]+)%s")
	if status == "failed" or status == "timed_out" or status == "cancelled" then
		return name
	end
	return line:match("^%s*✗ (.-) %(%d[%d%.]*ms%)%s*$")
end

local function listed(cases: { string }): string
	local shown = table.move(cases, 1, math.min(#cases, MAX_CASES), 1, {})
	local more = if #cases > MAX_CASES then (" and %d more"):format(#cases - MAX_CASES) else ""
	return table.concat(shown, " | ") .. more
end

function Failure.names(detail: string): { shards: { string }, cases: { string } }
	local shards: { string } = {}
	local cases: { string } = {}
	for shard in detail:gmatch("Shard ([%w_%.%-]+) failed:") do
		if not table.find(shards, shard) then
			table.insert(shards, shard)
		end
	end
	for line in detail:gmatch("[^\r\n]+") do
		local case = caseOf(line)
		if case and not table.find(cases, case) then
			table.insert(cases, case)
		end
	end
	return { shards = shards, cases = cases }
end

function Failure.shards(detail: string): { { name: string, reason: string, cases: { string } } }
	local found: { { name: string, reason: string, cases: { string } } } = {}
	local pending: { string } = {}
	for line in detail:gmatch("[^\r\n]+") do
		local case = caseOf(line)
		local name, reason = line:match("Shard ([%w_%.%-]+) failed:%s*(.-)%s*$")
		if case then
			if not table.find(pending, case) then
				table.insert(pending, case)
			end
		elseif name and reason then
			table.insert(found, { name = name, reason = reason, cases = pending })
			pending = {}
		end
	end
	return found
end

function Failure.shardLines(detail: string): { string }
	local lines: { string } = {}
	for _, shard in Failure.shards(detail) do
		local parts: { string } = {}
		if shard.reason ~= "" then
			table.insert(parts, shard.reason)
		end
		if #shard.cases > 0 then
			table.insert(parts, "cases " .. listed(shard.cases))
		end
		table.insert(lines, ("failed shard %s: %s"):format(shard.name, table.concat(parts, "; ")))
	end
	return lines
end

function Failure.summary(detail: string, log: string?): string
	local found = Failure.names(detail)
	local parts: { string } = {}
	if #found.shards > 0 then
		table.insert(parts, "failed shards " .. table.concat(found.shards, ", "))
	end
	if #found.cases > 0 then
		table.insert(parts, "failed cases " .. listed(found.cases))
	end
	if log then
		table.insert(parts, "full output in " .. log)
	end
	local line = table.concat(parts, "; ")
	if #found.shards == 0 and #found.cases == 0 then
		local flat = detail:gsub("%s+", " ")
		return if line == "" then flat else line .. "; " .. flat
	end
	return line
end

function Failure.brief(detail: string): string
	local line = Failure.summary(detail, nil)
	return if #line <= 400 then line else line:sub(1, 397) .. "..."
end

function Failure.record(dir: string, lane: string, detail: string): string?
	local ok, path = pcall(function(): string
		local folder = dir .. "/failures"
		fs.createDirectory(folder, { makeParents = true })
		local file = ("%s/%s-%d.log"):format(folder, lane, os.time())
		fs.writeStringToFile(file, detail .. "\n")
		return file
	end)
	return if ok then path else nil
end

return Failure
