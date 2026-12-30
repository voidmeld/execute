--!strict
local Files = require("../../tools/lib/ops-files")
local PassRecords = require("./pass-records")
local PathText = require("./path-text")
local Base = require("./unit-dependencies")
export type Git = Base.Git
export type Store = Base.Store
export type Records = Base.Records
export type Kind = Base.Kind
export type Hash = Base.Hash
export type Row = Base.Row
export type Named = Base.Named
export type Vendored = Base.Vendored
export type Tree = Base.Tree
export type Dependencies = Base.Dependencies
export type Lookup = Base.Lookup
export type Plan = Base.Plan
local vendoredPath = Base.vendoredPath
local UnitReuse = {
	commit = Base.api.commit,
	kind = Base.api.kind,
	literals = Base.api.literals,
	tree = Base.api.tree,
	tracked = Base.api.tracked,
	hash = Base.api.hash,
	edges = Base.api.edges,
	dependencies = Base.api.dependencies,
	STALE = Base.api.STALE,
}
local function reached(paths: { string }): (dependencies: Dependencies) -> { string }
	local text = "\n/" .. table.concat(paths, "/\n/") .. "/"
	local starts: { number } = table.create(#paths, 0)
	local at: { [string]: { string } } = {}
	local position = 1
	for index, path in paths do
		starts[index] = position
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
	for _, path in changed do
		if dependencies.paths[path] then
			return path
		end
	end
	if #dependencies.directories == 0 and (not dependencies.named or #dependencies.named == 0) then
		return nil
	end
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
		local noted = PathText.set(dependencies.generated)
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
	local partial: { [string]: boolean } = {}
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
