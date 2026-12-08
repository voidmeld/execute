--!strict
local fs = require("@std/fs")

local Failure = {}

local MAX_CASES = 4

function Failure.names(detail: string): { shards: { string }, cases: { string } }
	local shards: { string } = {}
	local cases: { string } = {}
	for shard in detail:gmatch("Shard ([%w_%.%-]+) failed:") do
		if not table.find(shards, shard) then
			table.insert(shards, shard)
		end
	end
	for line in detail:gmatch("[^\r\n]+") do
		local case = line:match("^%s*✗ (.-) %(%d[%d%.]*ms%)%s*$")
		if case and not table.find(cases, case) then
			table.insert(cases, case)
		end
	end
	return { shards = shards, cases = cases }
end

function Failure.summary(detail: string, log: string?): string
	local found = Failure.names(detail)
	local parts: { string } = {}
	if #found.shards > 0 then
		table.insert(parts, "failed shards " .. table.concat(found.shards, ", "))
	end
	if #found.cases > 0 then
		local shown = table.move(found.cases, 1, math.min(#found.cases, MAX_CASES), 1, {})
		local more = if #found.cases > MAX_CASES then (" and %d more"):format(#found.cases - MAX_CASES) else ""
		table.insert(parts, "failed cases " .. table.concat(shown, " | ") .. more)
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
