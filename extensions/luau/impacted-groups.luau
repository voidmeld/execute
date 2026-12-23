--!strict

export type Group = { name: string, entries: { string }, reads: { string }? }
export type Links = (path: string) -> { string }
export type Source = { read: (string) -> string?, aliases: { [string]: string }, links: Links? }

local function normalize(path: string): string?
	local parts: { string } = {}
	for part in path:gmatch("[^/]+") do
		if part == ".." then
			if #parts == 0 then
				return nil
			end
			table.remove(parts)
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return table.concat(parts, "/")
end

local function parent(path: string): string
	return path:match("^(.*)/[^/]*$") or ""
end

local function isInit(path: string): boolean
	local name = path:match("[^/]+$") or path
	return name == "init.luau" or name == "init.lua"
end

local function join(base: string, rest: string): string?
	return normalize(if base == "" then rest elseif rest == "" then base else base .. "/" .. rest)
end

local function requires(text: string): { string }
	local found: { string } = {}
	for _, spec in text:gmatch("require%s*%(?%s*([\"'])(.-)%1") do
		if spec then
			table.insert(found, spec)
		end
	end
	return found
end

local function aliases(source: Source): { [string]: string }
	local folded: { [string]: string } = {}
	for name, path in source.aliases do
		folded[name:lower()] = normalize(path) or ""
	end
	return folded
end

local function resolve(
	from: string,
	spec: string,
	folded: { [string]: string },
	exists: (string) -> boolean
): { string }
	local target: string?
	local alias, tail = spec:match("^@([^/]+)/?(.*)$")
	if alias then
		local name = alias:lower()
		local rest = tail or ""
		if name == "self" then
			target = join(if isInit(from) then parent(from) else (from:gsub("%.luau?$", "")), rest)
		elseif folded[name] then
			target = join(folded[name], rest)
		end
	elseif spec:sub(1, 2) == "./" or spec:sub(1, 3) == "../" then
		target = join(if isInit(from) then parent(parent(from)) else parent(from), spec)
	end
	if not target then
		return {}
	end
	local candidates = { target .. ".luau", target .. ".lua", target .. "/init.luau", target .. "/init.lua" }
	for _, candidate in candidates do
		if exists(candidate) then
			return { candidate }
		end
	end
	return candidates
end

local function changedDirectories(paths: { string }): { [string]: string }
	local dirs: { [string]: string } = {}
	for _, path in paths do
		local index = path:find("/", 1, true)
		while index do
			local prefix = path:sub(1, index)
			if dirs[prefix] == nil then
				dirs[prefix] = path
			end
			index = path:find("/", index + 1, true)
		end
	end
	return dirs
end

local Impacted = {}

function Impacted.linked(source: Source, links: { Links }): Source
	local all = table.clone(links)
	if source.links then
		table.insert(all, 1, source.links)
	end
	return {
		read = source.read,
		aliases = source.aliases,
		links = function(path)
			local found: { string } = {}
			for _, link in all do
				local targets = link(path)
				table.move(targets, 1, #targets, #found + 1, found)
			end
			return found
		end,
	}
end

function Impacted.select(paths: { string }, groups: { Group }, source: Source): ({ string }, { [string]: string })
	local folded = aliases(source)
	local texts: { [string]: string } = {}
	local missing: { [string]: boolean } = {}
	local function read(path: string): string?
		if missing[path] then
			return nil
		end
		local cached = texts[path]
		if cached == nil then
			cached = source.read(path)
			if cached then
				texts[path] = cached
			else
				missing[path] = true
			end
		end
		return cached
	end
	local function exists(path: string): boolean
		return read(path) ~= nil
	end
	local edges: { [string]: { string } } = {}
	local function dependencies(path: string): { string }
		local cached = edges[path]
		if cached then
			return cached
		end
		local found: { string } = {}
		local text = if path:match("%.luau?$") then read(path) else nil
		if text then
			for _, spec in requires(text) do
				for _, target in resolve(path, spec, folded, exists) do
					table.insert(found, target)
				end
			end
		end
		if source.links then
			local linked = source.links(path)
			table.move(linked, 1, #linked, #found + 1, found)
		end
		edges[path] = found
		return found
	end
	local changed: { [string]: boolean } = {}
	for _, path in paths do
		changed[path] = true
	end
	local dirs = changedDirectories(paths)
	local selected: { string } = {}
	local causes: { [string]: string } = {}
	for _, group in groups do
		local cause: string? = nil
		for _, pattern in group.reads or {} do
			for _, path in paths do
				if path:match(pattern) then
					cause = path
					break
				end
			end
			if cause then
				break
			end
		end
		local seen: { [string]: boolean } = {}
		local pending = table.clone(group.entries)
		while not cause and #pending > 0 do
			local path = table.remove(pending)
			if path and not seen[path] then
				seen[path] = true
				cause = if changed[path] then path else dirs[path]
				if not cause then
					local targets = dependencies(path)
					table.move(targets, 1, #targets, #pending + 1, pending)
				end
			end
		end
		if cause then
			table.insert(selected, group.name)
			causes[group.name] = cause
		end
	end
	return selected, causes
end

Impacted.requires = requires

return Impacted
