--!strict
local Impacted = require("./impacted-groups")

local PinLinks = {}

function PinLinks.values(lock: string): { [string]: string }
	if lock:match("^%s*$") then
		return {}
	end
	assert(not lock:find("'", 1, true), "the lock file has a single quote, but Lute writes double quotes")
	local packages = lock:match("%f[%w_]packages%s*=%s*(%b{})")
	assert(packages, "the lock file has no packages table")
	local entries: { [string]: string } = {}
	for key, body in packages:sub(2, -2):gmatch('%["([^"]+)"%]%s*=%s*(%b{})') do
		entries[key] = body
	end
	local direct = lock:gsub("%f[%w_]packages%s*=%s*%b{}", "", 1)
	local values: { [string]: string } = {}
	for name, key in direct:gmatch('([%w_%-]+)"?%]?%s*=%s*"([^"@]+@[^"]+)"') do
		local pending, seen, lines = { key }, { [key] = true }, {}
		while #pending > 0 do
			local current = assert(table.remove(pending))
			local body = assert(entries[current], "the lock file does not list " .. current)
			table.insert(lines, current .. body)
			for needed in (body:match("dependencies%s*=%s*(%b{})") or ""):gmatch('=%s*"([^"@]+@[^"]+)"') do
				if not seen[needed] then
					seen[needed] = true
					table.insert(pending, needed)
				end
			end
		end
		table.sort(lines)
		local id = "pin:" .. name:lower()
		values[id] = (values[id] or "") .. table.concat(lines, "\n")
	end
	return values
end

function PinLinks.changed(before: string, after: string): { string }
	local old, new = PinLinks.values(before), PinLinks.values(after)
	local found: { string } = {}
	for name, value in new do
		if old[name] ~= value then
			table.insert(found, name)
		end
	end
	for name in old do
		if new[name] == nil then
			table.insert(found, name)
		end
	end
	table.sort(found)
	return found
end

function PinLinks.source(source: Impacted.Source, lock: string, folders: { [string]: string }?): Impacted.Source
	local values = PinLinks.values(lock)
	local linked = Impacted.linked(source, {
		function(path)
			local found: { string } = {}
			for folder, name in folders or {} do
				if path:sub(1, #folder + 1) == folder .. "/" then
					table.insert(found, "pin:" .. name:lower())
				end
			end
			local text = if path:match("%.luau?$") then source.read(path) else nil
			for _, target in Impacted.requires(text or "") do
				local id = "pin:" .. (target:match("^@([^/]+)") or ""):lower()
				if values[id] then
					table.insert(found, id)
				end
			end
			return found
		end,
	})
	linked.read = function(path)
		return values[path] or source.read(path)
	end
	return linked
end

return PinLinks
