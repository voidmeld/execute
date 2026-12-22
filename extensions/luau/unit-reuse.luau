--!strict
local Impacted = require("./impacted-groups")
local PassRecords = require("./pass-records")

local UnitReuse = {}
UnitReuse.STALE = "a generated input or the runtime"

export type Git = PassRecords.Git
export type Store = PassRecords.Store
export type Records = { store: Store, root: string, keep: number, keepSeconds: number }
export type Kind = (path: string) -> string?
export type Hash = (paths: { string }) -> { [string]: string }
export type Row = { unit: string, entries: { string }, fixture: string? }
export type Named = { files: { string }, directories: { string } }
export type Vendored = { prefix: string, pins: { string } }
export type Tree = {
	source: Impacted.Source,
	kind: Kind,
	tracked: { [string]: boolean },
	vendored: Vendored?,
	edges: { [string]: { string } },
	named: { [string]: Named },
}
export type Dependencies = { paths: { [string]: boolean }, directories: { string }, generated: { string } }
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
export type Content = {
	tree: Tree,
	git: Git,
	revision: string,
	hash: Hash,
	digest: (text: string) -> string,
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
		local found = if table.find(top, path:match("^[^/]+") or "") then probe(path) else nil
		if found then
			kinds[path] = found
		else
			absent[path] = true
		end
		return found
	end
end

function UnitReuse.literals(text: string): { string }
	local found: { string } = {}
	local seen: { [string]: boolean } = {}
	local raw: { [string]: boolean } = {}
	for _, quote in { '"', "'", "`" } do
		local position = 1
		local close = "^([%w_%-%./]+)" .. quote
		while true do
			local start = string.find(text, quote, position, true)
			if not start then
				break
			end
			local literal = string.match(text, close, start + 1)
			position = if literal then start + #literal + 2 else start + 1
			if literal == nil or raw[literal] then
				continue
			end
			raw[literal] = true
			local path = literal:gsub("^%./", ""):gsub("^/+", ""):gsub("/+$", "")
			local parent = path == ".." or path:match("^%.%./") or path:match("/%.%./") or path:match("/%.%.$")
			if path ~= "" and path ~= "." and not parent and not path:find("//", 1, true) and not seen[path] then
				seen[path] = true
				table.insert(found, path)
			end
		end
	end
	return found
end

function UnitReuse.tree(source: Impacted.Source, kind: Kind, tracked: { [string]: boolean }, vendored: Vendored?): Tree
	return { source = source, kind = kind, tracked = tracked, vendored = vendored, edges = {}, named = {} }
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
			if text and (#text <= inline or path:find(":", 1, true)) then
				for _, id in masks do
					assert(id:match("^%x+$"), "invalid checkout id: " .. id)
					text = text:gsub(id, "<checkout>")
				end
				hashes[path] = "text " .. (text:gsub("\\", "\\\\"):gsub("\n", "\\n"))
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
	local stub: Impacted.Source = {
		aliases = tree.source.aliases,
		read = function(path: string): string?
			if path == file then
				return tree.source.read(path)
			end
			table.insert(probed, path)
			return if tree.source.read(path) then "" else nil
		end,
	}
	Impacted.select({}, { { name = file, entries = { file } } }, stub)
	if tree.source.links then
		local linked = tree.source.links(file)
		table.move(linked, 1, #linked, #probed + 1, probed)
	end
	tree.edges[file] = probed
	return probed
end

local function vendoredPath(tree: Tree, path: string): boolean
	local vendored = tree.vendored
	return vendored ~= nil and path:sub(1, #vendored.prefix) == vendored.prefix
end

local function named(file: string, direct: boolean, tree: Tree): Named
	local found: Named = { files = {}, directories = {} }
	local vendored = tree.vendored
	if vendored and vendoredPath(tree, file) then
		table.move(vendored.pins, 1, #vendored.pins, 1, found.files)
		return found
	elseif not tree.tracked[file] then
		return found
	end
	for _, literal in UnitReuse.literals(tree.source.read(file) or "") do
		local exists = tree.kind(literal)
		if exists == "file" then
			table.insert(found.files, literal)
		elseif exists == "dir" and (direct or literal:find("/", 1, true)) then
			table.insert(found.directories, literal)
		end
	end
	return found
end

function UnitReuse.dependencies(entries: { string }, tree: Tree): Dependencies
	local paths: { [string]: boolean } = {}
	local directories: { string } = {}
	local generated: { string } = {}
	local listed: { [string]: boolean } = {}
	local function note(path: string)
		local state = vendoredPath(tree, path) or path:match("^%.") ~= nil
		if not tree.tracked[path] and not state and not listed[path] then
			listed[path] = true
			table.insert(generated, path)
		end
	end
	local pending = table.clone(entries)
	local queued: { [string]: boolean } = {}
	for _, entry in entries do
		paths[entry] = true
		queued[entry] = true
	end
	while #pending > 0 do
		local file = table.remove(pending)
		local source = file ~= nil and file:match("%.luau?$") ~= nil and tree.source.read(file) ~= nil
		if file and (source or tree.source.links) then
			if source or tree.kind(file) == "file" or (file:find(":", 1, true) and tree.source.read(file)) then
				note(file)
			end
			for _, target in UnitReuse.edges(file, tree) do
				local directory = target:match("^(.+)/$")
				if directory then
					if not listed[target] then
						listed[target] = true
						table.insert(directories, directory)
					end
				elseif not queued[target] then
					queued[target] = true
					paths[target] = true
					table.insert(pending, target)
				end
			end
		end
		if file and source then
			local direct = table.find(entries, file) ~= nil
			local key = if direct then "entry:" .. file else file
			local found = tree.named[key] or named(file, direct, tree)
			tree.named[key] = found
			for _, path in found.files do
				paths[path] = true
				note(path)
			end
			for _, directory in found.directories do
				if not listed[directory .. "/"] then
					listed[directory .. "/"] = true
					table.insert(directories, directory)
				end
			end
		end
	end
	table.sort(generated)
	return { paths = paths, directories = directories, generated = generated }
end

function UnitReuse.cause(changed: { string }, dependencies: Dependencies): string?
	for _, path in changed do
		if dependencies.paths[path] then
			return path
		end
		for _, directory in dependencies.directories do
			if path:sub(1, #directory + 1) == directory .. "/" then
				return path
			end
		end
	end
	return nil
end

function UnitReuse.stamp(runtime: string, dependencies: Dependencies, hashes: { [string]: string }): string?
	local lines = { runtime }
	for _, path in dependencies.generated do
		local hash = hashes[path]
		if hash == nil then
			return nil
		end
		table.insert(lines, hash .. " " .. path)
	end
	return table.concat(lines, "\n")
end

local function computes(text: string): boolean
	for prior, argument in (" " .. text):gmatch("([^%w_])require%f[^%w_]%s*([^\n]*)") do
		local literal = argument
			and (argument:match("^[\"'][^\"']*[\"']") or argument:match("^%(%s*[\"'][^\"']*[\"']%s*%)"))
		if not literal and prior ~= "." and prior ~= ":" then
			return true
		end
	end
	return false
end

function UnitReuse.keys(rows: { Row }, content: Content): { [string]: string }
	local tree = content.tree
	local ok, output = content.git({ "ls-tree", "-r", "-t", "-z", content.revision })
	assert(ok, "cannot list the files of " .. content.revision)
	local values: { [string]: string } = {}
	local modules: { string } = {}
	for row in output:gmatch("[^%z]+") do
		local object, path = row:match("^%d+ %w+ (%x+)\t(.+)$")
		assert(object and path, "cannot read the files of " .. content.revision)
		values[path] = object
		if path:match("%.luau?$") then
			table.insert(modules, path .. " " .. object)
		end
	end
	local every = "every module " .. content.digest(table.concat(modules, "\n"))
	local inputs: { [string]: { string } } = {}
	local open: { [string]: boolean } = {}
	local wanted: { string } = {}
	local asked: { [string]: boolean } = {}
	for _, row in rows do
		local dependencies = UnitReuse.dependencies(row.entries, tree)
		local paths = table.clone(dependencies.directories)
		for path in dependencies.paths do
			table.insert(paths, path)
			local text = if path:match("%.luau?$") and tree.tracked[path] then tree.source.read(path) else nil
			open[row.unit] = open[row.unit] or (text ~= nil and computes(text))
			if values[path] == nil and not asked[path] then
				asked[path] = true
				if tree.source.read(path) or tree.kind(path) == "file" then
					table.insert(wanted, path)
				elseif tree.kind(path) == nil then
					values[path] = "absent"
				end
			end
		end
		inputs[row.unit] = paths
	end
	for path, hash in content.hash(wanted) do
		values[path] = hash
	end
	local keys: { [string]: string } = {}
	for unit, paths in inputs do
		local lines = { "unit " .. unit, if open[unit] then every else "" }
		local known = true
		for _, path in paths do
			known = known and values[path] ~= nil
			table.insert(lines, path .. " " .. (values[path] or ""))
		end
		if known then
			table.sort(lines)
			keys[unit] = content.digest(table.concat(lines, "\n"))
		end
	end
	return keys
end

local function folder(records: Records, group: string, unit: string): string
	return records.root .. "/" .. PassRecords.name("group", group) .. "/" .. PassRecords.name("unit", unit)
end

type Entry = { commit: string, file: string, modified: number }

local function entries(records: Records, directory: string): { Entry }
	local found: { Entry } = {}
	for _, entry in records.store.list(directory) do
		if not entry.directory and entry.name:match("^%x+$") then
			table.insert(
				found,
				{ commit = entry.name, file = directory .. "/" .. entry.name, modified = entry.modified }
			)
		end
	end
	table.sort(found, function(a: Entry, b: Entry): boolean
		if a.modified ~= b.modified then
			return a.modified > b.modified
		end
		return a.commit < b.commit
	end)
	return found
end

function UnitReuse.recorded(records: Records, group: string, unit: string, stamp: string): ({ string }, boolean)
	local commits: { string } = {}
	local found = entries(records, folder(records, group, unit))
	for _, entry in found do
		if records.store.read(entry.file) == PassRecords.sealed(stamp) then
			table.insert(commits, entry.commit)
		end
	end
	return commits, #found > 0
end

function UnitReuse.record(records: Records, group: string, unit: string, commit: string, stamp: string, now: number)
	assert(commit:match("^%x+$"), "invalid commit: " .. commit)
	local directory = folder(records, group, unit)
	records.store.write(directory .. "/" .. commit, PassRecords.sealed(stamp))
	local kept = 1
	for _, entry in entries(records, directory) do
		if entry.commit ~= commit then
			if kept >= records.keep or now - entry.modified > records.keepSeconds then
				records.store.remove(entry.file)
			else
				kept += 1
			end
		end
	end
end

function UnitReuse.plan(lookup: Lookup): Plan
	local diffs: { [string]: { string } } = {}
	local unknown: { [string]: boolean } = {}
	local function changed(since: string): { string }?
		if unknown[since] then
			return nil
		end
		local cached = diffs[since]
		if cached == nil then
			local ok, output = lookup.git({ "diff", "--name-only", "--no-renames", since, lookup.commit })
			if not ok then
				unknown[since] = true
				return nil
			end
			local paths: { string } = {}
			for line in output:gmatch("[^\r\n]+") do
				table.insert(paths, line)
			end
			diffs[since] = paths
			cached = paths
		end
		return cached
	end
	local dependencies: { Dependencies } = {}
	local generated: { string } = {}
	local hashed: { [string]: boolean } = {}
	for index, row in lookup.rows do
		dependencies[index] = UnitReuse.dependencies(row.entries, lookup.tree)
		for _, path in dependencies[index].generated do
			if not hashed[path] then
				hashed[path] = true
				table.insert(generated, path)
			end
		end
	end
	local hashes = lookup.hash(generated)
	local plan: Plan = { skips = {}, causes = {}, stamps = {} }
	for index, row in lookup.rows do
		local stamp = UnitReuse.stamp(lookup.runtime, dependencies[index], hashes)
		plan.stamps[index] = stamp
		local recorded: { string }, known = {}, false
		if stamp then
			recorded, known = UnitReuse.recorded(lookup.records, lookup.group, row.unit, stamp)
		end
		if known and #recorded == 0 then
			plan.causes[index] = UnitReuse.STALE
		end
		for _, since in recorded do
			local paths = changed(since)
			local cause = if paths then UnitReuse.cause(paths, dependencies[index]) else "unknown commit " .. since
			if cause == nil then
				plan.skips[index] = since
				break
			end
			plan.causes[index] = plan.causes[index] or cause
		end
	end
	local partial: { [string]: boolean } = {}
	for index, row in lookup.rows do
		if row.fixture and not plan.skips[index] then
			partial[row.fixture] = true
		end
	end
	for index, row in lookup.rows do
		if row.fixture and partial[row.fixture] and plan.skips[index] then
			plan.skips[index] = nil
			plan.causes[index] = "fixture " .. row.fixture
		end
	end
	return plan
end

return UnitReuse
