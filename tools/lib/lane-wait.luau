--!strict
local fs = require("@std/fs")
local json = require("@std/json")
local Files = require("./ops-files")

type Snapshot = { [string]: string }

export type Block = {
	timeout: number?,
	release: string,
	identity: (number) -> string?,
	now: () -> number,
}

local function snapshot(root: string, block: Block?): Snapshot
	local current: Snapshot = {}
	local function observe(path: string)
		local ok, body = pcall(fs.readFileToString, root .. "/" .. path)
		if ok then
			current[path] = body
		elseif fs.exists(root .. "/" .. path) then
			error(body)
		end
	end
	for _, dir in if block then { "reports" } else { "reports", "next" } do
		if fs.exists(root .. "/" .. dir) then
			for _, entry in fs.listDirectory(root .. "/" .. dir) do
				if
					entry.type == "file"
					and entry.name:match("%.txt$")
					and not (block and entry.name:match("%.%d+%.txt$"))
				then
					observe(dir .. "/" .. entry.name)
				end
			end
		end
	end
	for line in (Files.readFile(root .. "/runs.tsv") or ""):gmatch("[^\n]+") do
		local fields = line:split("\t")
		if block then
			local lane, pid = fields[1], tonumber(fields[5])
			local exited = fields[7] == "exited without a report"
			local stopped = fields[7] ~= "reported" and pid and fields[6] ~= "-" and block.identity(pid) ~= fields[6]
			if fields[9] ~= "continue" and (exited or stopped) then
				current["exit/" .. lane .. "/" .. fields[4]] = "exited without a report"
			end
		elseif fields[9] == "continue" then
			current["continue/" .. fields[1]] = "continuation queued"
		end
	end
	if block then
		local lines = {}
		for line in (Files.readFile(block.release .. "/releases") or ""):gmatch("[^\n]+") do
			if not line:match("^STARTED ") then
				table.insert(lines, line .. "\n")
			end
		end
		current["release/releases"] = table.concat(lines)
	end
	observe("land-queue/results")
	return current
end

return function(root: string, pause: (number) -> (), emit: (string) -> (), block: Block?)
	fs.createDirectory(root, { makeParents = true })
	local cursor = root .. "/wait-snapshot.json"
	local saved = if block then nil else Files.readFile(cursor)
	local previous: Snapshot = if block then snapshot(root, block) else {}
	local deadline = if block and block.timeout then block.now() + block.timeout else nil
	if saved then
		local decoded = json.deserialize(saved)
		assert(type(decoded) == "table", "invalid wait snapshot")
		for path, body in decoded do
			if type(path) == "string" then
				assert(type(body) == "string", "invalid wait snapshot entry")
				previous[path] = body
			end
		end
	end
	while true do
		if block then
			local remaining = if deadline then deadline - block.now() else 2
			if remaining <= 0 then
				return
			end
			pause(math.min(2, remaining))
		end
		local current = snapshot(root, block)
		local changes = {}
		local paths = {}
		for path in current do
			table.insert(paths, path)
		end
		table.sort(paths)
		for _, path in paths do
			local body = current[path]
			local prior = previous[path]
			if body ~= prior then
				local delta = if prior and body:sub(1, #prior) == prior then body:sub(#prior + 1) else body
				if block then
					local lane = path:match("^exit/(.+)/%d+$")
					if lane then
						if (current["reports/" .. lane .. ".txt"] or "") == "" then
							table.insert(changes, lane .. "\t" .. body)
						end
					elseif path:match("^reports/") and body ~= "" then
						table.insert(changes, path .. "\t" .. delta)
					elseif not path:match("^reports/") then
						for line in delta:gmatch("[^\n]+") do
							table.insert(changes, path .. "\t" .. line)
						end
					end
				else
					table.insert(changes, path .. "\t" .. delta:gsub("%s+", " "):sub(1, 160))
				end
			end
		end
		for path in previous do
			if not block and current[path] == nil then
				table.insert(changes, path .. "\tremoved")
			end
		end
		if #changes > 0 then
			if not block then
				table.sort(changes)
			end
			for _, line in changes do
				emit(line)
			end
			if block then
				return
			end
			local document: json.Object = {}
			for path, body in current do
				document[path] = body
			end
			Files.writeFile(cursor, json.serialize(document))
			return
		end
		if block then
			previous = current
		else
			pause(2)
		end
	end
end
