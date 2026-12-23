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

local function reached(paths: { string }): (dependencies: Dependencies) -> { string }
	local text = "\n/" .. table.concat(paths, "/\n/") .. "/"
	local starts: { number } = {}
	local at: { [string]: { string } } = {}
	local position = 1
	for _, path in paths do
		table.insert(starts, position)
		position += #path + 3
		local name: string? = path
		while name do
			at[name] = at[name] or {}
			table.insert(at[name], path)
			name = name:match("^(.+)/[^/]*$")
		end
	end
	local matches: { [string]: { string } } = {}
	local function match(pattern: string): { string }
		local found = matches[pattern]
		if found then
			return found
		end
		found = {}
		matches[pattern] = found
		for piece in pattern:gsub("%[^\n%]%*", "\n"):gmatch("[^\n]+") do
			if not text:find(piece:gsub("%%(%p)", "%1"), 1, true) then
				return found
			end
		end
		local index = 1
		while index <= #paths do
			local first = text:find(pattern, starts[index])
			if not first then
				break
			end
			while index < #paths and starts[index + 1] <= first do
				index += 1
			end
			table.insert(found, paths[index])
			index += 1
		end
		return found
	end
	local appeared: { [Named]: { string } } = {}
	return function(dependencies: Dependencies): { string }
		local found: { string } = {}
		local seen: { [string]: boolean } = {}
		local function add(more: { string })
			for _, path in more do
				if not seen[path] then
					seen[path] = true
					table.insert(found, path)
				end
			end
		end
		for _, path in paths do
			if dependencies.paths[path] and not seen[path] then
				seen[path] = true
				table.insert(found, path)
			end
		end
		for _, directory in dependencies.directories do
			add(at[directory] or {})
		end
		for _, scan in dependencies.named or {} do
			local new = appeared[scan]
			if new == nil then
				local once: { [string]: boolean } = {}
				for name in scan.absent or {} do
					for _, path in at[name] or {} do
						once[path] = true
					end
				end
				for _, pattern in scan.built or {} do
					for _, path in match(pattern) do
						once[path] = true
					end
				end
				new = {}
				for path in once do
					table.insert(new, path)
				end
				table.sort(new)
				appeared[scan] = new
			end
			add(new)
		end
		return found
	end
end

function UnitReuse.cause(changed: { string }, dependencies: Dependencies): string?
	return reached(changed)(dependencies)[1]
end

function UnitReuse.stamp(runtime: string, dependencies: Dependencies, hashes: { [string]: string }): string?
	local lines = table.clone(dependencies.links or {})
	for _, path in dependencies.generated do
		local hash = hashes[path]
		if hash == nil then
			return nil
		end
		table.insert(lines, hash .. " " .. path)
	end
	return runtime .. (if #lines > 0 then "\n" .. Files.sha256(table.concat(lines, "\n")) else "")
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
	local expected = PassRecords.sealed(stamp)
	local found = entries(records, folder(records, group, unit))
	for _, entry in found do
		if records.store.read(entry.file) == expected then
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

local OTHERS = { "ls-files", "-z", "--others", "--", ".", ":(exclude,glob).*/**" }

local function untracked(lookup: Lookup): (dependencies: Dependencies) -> string?
	local ok, output = lookup.git(OTHERS)
	local others: { string } = {}
	for path in (if ok then output else ""):gmatch("[^\0]+") do
		if not vendoredPath(lookup.tree, path) then
			table.insert(others, path)
		end
	end
	local reach = reached(others)
	return function(dependencies: Dependencies): string?
		if not ok then
			return "untracked files that Git cannot list"
		end
		local noted: { [string]: boolean } = {}
		for _, path in dependencies.generated do
			noted[path] = true
		end
		for _, path in reach(dependencies) do
			if not noted[path] then
				table.insert(dependencies.generated, path)
			end
		end
		table.sort(dependencies.generated)
		return nil
	end
end

function UnitReuse.plan(lookup: Lookup): Plan
	local diffs: { [string]: (dependencies: Dependencies) -> { string } } = {}
	local unknown: { [string]: boolean } = {}
	local function cause(since: string, dependencies: Dependencies): string?
		if not diffs[since] and not unknown[since] then
			local ok, output = lookup.git({ "diff", "--name-only", "--no-renames", since, lookup.commit, "-z" })
			local paths: { string } = {}
			for path in output:gmatch("[^\r\n\0]+") do
				table.insert(paths, path)
			end
			unknown[since] = not ok
			diffs[since] = reached(paths)
		end
		return if unknown[since] then "unknown commit " .. since else diffs[since](dependencies)[1]
	end
	local extend = untracked(lookup)
	local dependencies: { Dependencies } = {}
	local generated: { string } = {}
	local hashed: { [string]: boolean } = {}
	for index, row in lookup.rows do
		local found = UnitReuse.dependencies(row.entries, lookup.tree)
		found.open = found.open or extend(found)
		dependencies[index] = found
		for _, path in found.generated do
			if not hashed[path] then
				hashed[path] = true
				table.insert(generated, path)
			end
		end
	end
	local hashes = lookup.hash(generated)
	local plan: Plan = { skips = {}, causes = {}, stamps = {} }
	for index, row in lookup.rows do
		local open = dependencies[index].open
		local stamp = if open then nil else UnitReuse.stamp(lookup.runtime, dependencies[index], hashes)
		plan.stamps[index] = stamp
		plan.causes[index] = open
		local recorded: { string }, known = {}, false
		if stamp then
			recorded, known = UnitReuse.recorded(lookup.records, lookup.group, row.unit, stamp)
		end
		if known and #recorded == 0 then
			plan.causes[index] = UnitReuse.STALE
		end
		for _, since in recorded do
			local problem = cause(since, dependencies[index])
			if problem == nil then
				plan.skips[index] = since
				plan.causes[index] = nil
				break
			end
			plan.causes[index] = plan.causes[index] or problem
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
