--!strict
local Files = require("../../tools/lib/ops-files")
local Impacted = require("./impacted-groups")
local PassRecords = require("./pass-records")
local SourceText = require("./source-text")
local UnitReuse = {}
UnitReuse.STALE = "a generated input or the runtime"
export type Git = PassRecords.Git
export type Store = PassRecords.Store
export type Records = { store: Store, root: string, keep: number, keepSeconds: number }
export type Kind = (path: string) -> string?
export type Hash = (paths: { string }) -> { [string]: string }
export type Row = { unit: string, entries: { string }, fixture: string? }
export type Named = {
	files: { string },
	directories: { string },
	absent: { [string]: boolean }?,
	built: { string }?,
}
export type Vendored = { prefix: string, pins: { string } }
export type Tree = {
	source: Impacted.Source,
	kind: Kind,
	tracked: { [string]: boolean },
	vendored: Vendored?,
	edges: { [string]: { string } },
	named: { [string]: Named },
	links: { [string]: string }?,
	aliases: { [string]: { string } }?,
}
export type Dependencies = {
	paths: { [string]: boolean },
	directories: { string },
	generated: { string },
	named: { Named }?,
	links: { string }?,
	open: string?,
}
export type Lookup = {
	records: Records,
	group: string,
	runtime: string,
	commit: string,
	rows: { Row },
	tree: Tree,
	git: Git,
	hash: Hash,
}
export type Plan = { skips: { [number]: string }, causes: { [number]: string }, stamps: { [number]: string } }
function UnitReuse.commit(git: Git, fresh: boolean, runtime: string?): string?
	if fresh or runtime == nil or runtime == "" then
		return nil
	end
	local statusOk, status = git({ "status", "--porcelain", "--untracked-files=normal" })
	if not statusOk or status ~= "" then
		return nil
	end
	local prefixOk, prefix = git({ "rev-parse", "--show-prefix" })
	if not prefixOk or not prefix:match("^%s*$") then
		return nil
	end
	local headOk, head = git({ "rev-parse", "HEAD" })
	if not headOk then
		return nil
	end
	return head:match("^(%x+)%s*$")
end
function UnitReuse.kind(top: { string }, probe: (path: string) -> string?): Kind
	local topSet: { [string]: boolean } = {}
	for _, name in top do
		topSet[name] = true
	end
	local kinds: { [string]: string } = {}
	local absent: { [string]: boolean } = {}
	return function(path: string): string?
		if absent[path] then
			return nil
		end
		local cached = kinds[path]
		if cached then
			return cached
		end
		local found = if topSet[path:match("^[^/]+") or ""] then probe(path) else nil
		if found then
			kinds[path] = found
		else
			absent[path] = true
		end
		return found
	end
end
local function normalized(literal: string): string?
	local path = literal:gsub("//+", "/"):gsub("^%./", ""):gsub("^/", ""):gsub("/$", "")
	local padded = "/" .. path .. "/"
	return if path == "" or padded:find("/%.%.?/") or path:find("\n", 1, true) then nil else path
end
function UnitReuse.literals(text: string): { string }
	local found: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, literal in SourceText.scan(text).literals do
		local path = normalized(literal)
		if path and not seen[path] then
			seen[path] = true
			table.insert(found, path)
		end
	end
	return found
end
function UnitReuse.tree(source: Impacted.Source, kind: Kind, tracked: { [string]: boolean }, vendored: Vendored?): Tree
	return {
		source = source,
		kind = kind,
		tracked = tracked,
		vendored = vendored,
		edges = {},
		named = {},
		links = {},
		aliases = {},
	}
end
function UnitReuse.tracked(git: Git): { [string]: boolean }?
	local ok, output = git({ "ls-files", "-z" })
	if not ok then
		return nil
	end
	local tracked: { [string]: boolean } = {}
	for path in output:gmatch("[^\0]+") do
		tracked[path] = true
	end
	return tracked
end
function UnitReuse.hash(git: Git, read: (path: string) -> string?, masks: { string }, inline: number): Hash
	return function(paths: { string }): { [string]: string }
		local hashes: { [string]: string } = {}
		local blobs: { string } = {}
		for _, path in paths do
			local text = read(path)
			if text then
				for _, id in masks do
					assert(id:match("^%x+$"), "invalid checkout id: " .. id)
					text = text:gsub(id, "<checkout>")
				end
				hashes[path] = if #text <= inline
					then "text " .. (text:gsub("\\", "\\\\"):gsub("\n", "\\n"))
					else "sha256 " .. Files.sha256(text)
			else
				table.insert(blobs, path)
			end
		end
		for first = 1, #blobs, 200 do
			local batch = table.move(blobs, first, math.min(first + 199, #blobs), 1, {})
			local ok, output = git({ "hash-object", "--", table.unpack(batch) })
			local index = 0
			for blob in (if ok then output else ""):gmatch("%x+") do
				index += 1
				hashes[batch[index]] = blob
			end
		end
		return hashes
	end
end
function UnitReuse.edges(file: string, tree: Tree): { string }
	local cached = tree.edges[file]
	if cached then
		return cached
	end
	local probed: { string } = {}
	local fileText = tree.source.read(file)
	local stub: Impacted.Source = {
		aliases = tree.source.aliases,
		read = function(path: string): string?
			if path == file then
				return fileText
			end
			table.insert(probed, path)
			return if tree.source.read(path) then "" else nil
		end,
	}
	Impacted.select({}, { { name = file, entries = { file } } }, stub)
	if tree.source.links then
		local linked = table.clone(tree.source.links(file))
		table.move(linked, 1, #linked, #probed + 1, probed)
		table.sort(linked)
		if tree.links and #linked > 0 then
			tree.links[file] = Files.sha256(table.concat(linked, "\n")) .. " " .. file
		end
	end
	if tree.aliases then
		local used: { string } = {}
		if fileText and fileText:find("@", 1, true) then
			local folded: { [string]: string } = {}
			for alias, path in tree.source.aliases do
				local lower = alias:lower()
				folded[lower] = "@" .. lower .. " " .. path
			end
			for name in fileText:gmatch("[\"']@([^/\"']+)") do
				local entry = folded[name:lower()]
				if entry then
					table.insert(used, entry)
				end
			end
		end
		tree.aliases[file] = used
	end
	tree.edges[file] = probed
	return probed
end
local function vendoredPath(tree: Tree, path: string): boolean
	local vendored = tree.vendored
	return vendored ~= nil and path:sub(1, #vendored.prefix) == vendored.prefix
end
local RUN = "([%w_@%.%-/" .. SourceText.HOLE .. "\128-\255]+)()"
local WILD = "[*?+%[{<$%%]"
local function matcher(built: string): string?
	local hole = SourceText.HOLE
	local parts: { string } = {}
	local anchored = false
	local path = built:gsub("^.*%.%.?/", ""):gsub("^[/" .. hole .. "]*/", "")
	for part in (path .. "/"):gmatch("([^/]*)/") do
		if part ~= "" then
			local literal = part:gsub(hole .. "%.[%w%.]*$", "")
			anchored = anchored or (literal:find("%w") ~= nil and (built:find("[/%.]") ~= nil))
			table.insert(parts, (part:gsub("%p", "%%%0"):gsub(hole .. "+", "[^\n]*")))
		end
	end
	return if anchored then "/" .. table.concat(parts, "/") .. "/" else nil
end
local function runs(text: string): { string }
	local found: { string } = {}
	for run, stop in text:gmatch(RUN) do
		local after = tonumber(stop) or #text + 1
		local path = run:gsub("^@+", "")
		if text:find("^" .. WILD, after) then
			path = path:match("^.*/") or path
		else
			path = path:gsub("([%w_])%.+$", "%1")
		end
		if path:find("%w") then
			table.insert(found, path)
		end
	end
	return found
end
local function named(file: string, direct: boolean, tree: Tree): Named
	local found: Named = { files = {}, directories = {} }
	local vendored = tree.vendored
	if vendored and vendoredPath(tree, file) then
		table.move(vendored.pins, 1, #vendored.pins, 1, found.files)
		return found
	elseif not tree.tracked[file] and tree.kind(file) ~= "file" then
		return found
	end
	local scan = SourceText.scan(tree.source.read(file) or "")
	local absent: { [string]: boolean } = {}
	local built: { string } = {}
	local folder = file:match("^(.+)/[^/]*$") or "."
	local seen: { [string]: boolean } = {}
	local function add(text: string, word: boolean, prose: boolean?)
		local key = (if word then "word " else "path ") .. text
		if seen[key] then
			return
		end
		seen[key] = true
		local path = if text:find(SourceText.HOLE, 1, true) then nil else normalized(text)
		if path == nil then
			local pattern = if text:find("\n", 1, true) then nil else matcher(text)
			if pattern then
				table.insert(built, pattern)
			end
			return
		end
		local plain = prose and word and not path:find(".", 1, true)
		local function checkCandidate(candidate: string)
			local kind = if plain and not tree.tracked[candidate] then nil else tree.kind(candidate) or "absent"
			if kind == "file" then
				table.insert(found.files, candidate)
			elseif kind == "dir" and not word then
				table.insert(found.directories, candidate)
			elseif kind == "absent" and (not word or path:find("%.%a")) then
				absent[candidate] = true
			end
		end
		checkCandidate(path)
		if folder ~= "." then
			checkCandidate(folder .. "/" .. path)
		end
	end
	for _, literal in scan.literals do
		add(literal, not direct and not (normalized(literal) or "/"):find("/", 1, true))
	end
	for _, text in scan.texts do
		for line in text:gmatch("[^\n]+") do
			if line:find("[^/]/") then
				add(line:match("^%s*(.-)%s*$") or line, false)
			end
			for _, run in runs(line) do
				add(run, not run:find("[^/]/"), true)
			end
		end
	end
	found.absent, found.built = absent, built
	return found
end
function UnitReuse.dependencies(entries: { string }, tree: Tree): Dependencies
	local paths: { [string]: boolean } = {}
	local directories: { string } = {}
	local generated: { string } = {}
	local scanned: { Named } = {}
	local links: { string } = {}
	local dependencies: Dependencies =
		{ paths = paths, directories = directories, generated = generated, named = scanned, links = links }
	if #entries == 0 then
		dependencies.open = "no entries"
	end
	local listed: { [string]: boolean } = {}
	local function note(path: string)
		if not tree.tracked[path] and not vendoredPath(tree, path) and not listed[path] then
			listed[path] = true
			table.insert(generated, path)
		end
	end
	local function under(directory: string)
		if not listed[directory .. "/"] then
			listed[directory .. "/"] = true
			table.insert(directories, directory)
		end
	end
	local pending = table.clone(entries)
	local queued: { [string]: boolean } = {}
	local entrySet: { [string]: boolean } = {}
	for _, entry in entries do
		paths[entry] = true
		queued[entry] = true
		entrySet[entry] = true
		if tree.kind(entry) == "dir" then
			under(entry)
		elseif not tree.tracked[entry] and tree.kind(entry) ~= "file" and tree.source.read(entry) == nil then
			dependencies.open = dependencies.open or entry .. " is not a file"
		end
	end
	while #pending > 0 do
		local file = assert(table.remove(pending))
		local text = tree.source.read(file)
		if text then
			note(file)
		end
		if text and (file:match("%.luau?$") or tree.source.links) then
			for _, target in UnitReuse.edges(file, tree) do
				local directory = target:match("^(.+)/$")
				if directory then
					under(directory)
				elseif not queued[target] then
					queued[target] = true
					paths[target] = true
					table.insert(pending, target)
				end
			end
			local linked = if tree.links then tree.links[file] else nil
			if linked then
				table.insert(links, linked)
			end
			for _, alias in if tree.aliases then tree.aliases[file] or {} else {} do
				if not listed[alias] then
					listed[alias] = true
					table.insert(links, alias)
				end
			end
		end
		if text and file:match("%.luau?$") then
			local direct = entrySet[file] == true
			local key = if direct then "entry:" .. file else file
			local found = tree.named[key] or named(file, direct, tree)
			tree.named[key] = found
			table.insert(scanned, found)
			for _, path in found.files do
				paths[path] = true
				note(path)
			end
			for _, directory in found.directories do
				under(directory)
			end
		end
	end
	table.sort(generated)
	table.sort(links)
	return dependencies
end

local api = UnitReuse

return { vendoredPath = vendoredPath, api = api }
