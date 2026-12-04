--!strict
local fs = require("@std/fs")
local json = require("@std/json")
local Files = require("./ops-files")

type Snapshot = { [string]: string }

local function snapshot(root: string): Snapshot
	local current: Snapshot = {}
	local function observe(path: string)
		local ok, body = pcall(fs.readFileToString, root .. "/" .. path)
		if ok then
			current[path] = body
		elseif fs.exists(root .. "/" .. path) then
			error(body)
		end
	end
	for _, dir in { "reports", "next" } do
		if fs.exists(root .. "/" .. dir) then
			for _, entry in fs.listDirectory(root .. "/" .. dir) do
				if entry.type == "file" and entry.name:match("%.txt$") then
					observe(dir .. "/" .. entry.name)
				end
			end
		end
	end
	for line in (Files.readFile(root .. "/runs.tsv") or ""):gmatch("[^\n]+") do
		local fields = line:split("\t")
		if fields[9] == "continue" then
			current["continue/" .. fields[1]] = "continuation queued"
		end
	end
	observe("land-queue/results")
	return current
end

return function(root: string, pause: (number) -> (), emit: (string) -> ())
	fs.createDirectory(root, { makeParents = true })
	local cursor = root .. "/wait-snapshot.json"
	local saved = Files.readFile(cursor)
	local previous: Snapshot = {}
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
		local current = snapshot(root)
		local changes = {}
		for path, body in current do
			local prior = previous[path]
			if body ~= prior then
				local delta = if prior and body:sub(1, #prior) == prior then body:sub(#prior + 1) else body
				table.insert(changes, path .. "\t" .. delta:gsub("%s+", " "):sub(1, 160))
			end
		end
		for path in previous do
			if current[path] == nil then
				table.insert(changes, path .. "\tremoved")
			end
		end
		if #changes > 0 then
			table.sort(changes)
			for _, line in changes do
				emit(line)
			end
			local document: json.Object = {}
			for path, body in current do
				document[path] = body
			end
			Files.writeFile(cursor, json.serialize(document))
			return
		end
		pause(2)
	end
end
