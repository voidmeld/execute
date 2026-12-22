--!strict
local Impacted = require("../luau/impacted-groups")
local json = require("@std/json")

local ProjectLinks = {}

local function within(base: string, rest: string): string?
	local parts: { string } = {}
	for part in (base .. "/" .. rest):gsub("\\", "/"):gmatch("[^/]+") do
		if part == ".." then
			if not table.remove(parts) then
				return nil
			end
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return table.concat(parts, "/")
end

local function join(base: string, rest: string): string
	return (assert(within(base, rest), "a project path leaves the repository: " .. rest))
end

local function pattern(glob: string): string
	local out: { string } = { "^" }
	local position = 1
	while position <= #glob do
		local rest = glob:sub(position)
		if rest:sub(1, 3) == "**/" then
			table.insert(out, "\0")
			position += 3
		elseif rest:sub(1, 2) == "**" then
			table.insert(out, ".*")
			position += 2
		else
			local letter = rest:sub(1, 1)
			table.insert(
				out,
				if letter == "*" then "[^/]*" elseif letter == "?" then "[^/]" else (letter:gsub("%p", "%%%0"))
			)
			position += 1
		end
	end
	return table.concat(out) .. "$"
end

local function matches(path: string, glob: string): boolean
	local before, after = glob:match("^(.-)\0(.*)$")
	if not before or not after then
		return path:match(glob) ~= nil
	end
	if matches(path, before .. after) then
		return true
	end
	return matches(path, before .. ".*/" .. after)
end

function ProjectLinks.mounts(project: string, text: string, paths: { string }): { string }
	local base = project:match("^(.*)/[^/]+$") or ""
	local manifest = assert(json.asObject(json.deserialize(text)), project .. " is not a project")
	local ignored: { string } = {}
	for _, glob in json.asArray(manifest.globIgnorePaths) or {} do
		assert(type(glob) == "string", project .. " has a globIgnorePaths entry that is not text")
		table.insert(ignored, pattern(glob))
	end
	local mounted: { string } = {}
	local function collect(node: json.Object)
		local target = node["$path"]
		local optional = json.asObject(target)
		local path = if optional then optional.optional else target
		if type(path) == "string" then
			table.insert(mounted, join(base, path))
		end
		for name, value in node do
			local child = if type(name) == "string" and name:sub(1, 1) ~= "$" then json.asObject(value) else nil
			if child then
				collect(child)
			end
		end
	end
	collect(assert(json.asObject(manifest.tree), project .. " has no tree"))
	local found: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, mount in mounted do
		local any = false
		local prefix = if mount == "" then "" else mount .. "/"
		for _, path in paths do
			local inside = path:sub(1, #prefix) == prefix
			if path ~= mount and not inside then
				continue
			end
			any = true
			local relative = if base == "" then path else path:sub(#base + 2)
			local skip = path == project
			for _, glob in if inside and (base == "" or path:sub(1, #base + 1) == base .. "/") then ignored else {} do
				skip = skip or matches(relative, glob)
			end
			if not skip and not seen[path] then
				seen[path] = true
				table.insert(found, path)
			end
		end
		if not any then
			table.insert(found, mount)
			table.insert(found, prefix)
		end
	end
	return found
end

function ProjectLinks.links(read: (path: string) -> string?, paths: { string }): Impacted.Links
	return function(path)
		local project = path:match("%.project%.json$") ~= nil
		local text = if project or path:match("%.luau?$") then read(path) else nil
		if not text then
			return {}
		elseif project then
			return ProjectLinks.mounts(path, text, paths)
		end
		local found: { string } = {}
		local folder = path:match("^(.*)/[^/]+$") or ""
		for _, literal in text:gmatch("([\"'`])([%w_%-%./]+%.project%.json)%1") do
			for _, base in { "", folder } do
				local target = within(base, literal or "")
				if target then
					table.insert(found, target)
				end
			end
		end
		return found
	end
end

return ProjectLinks
