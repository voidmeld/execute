--!strict
local fs = require("@std/fs")
local Files = require("./ops-files")

local Retention = {}
export type Set = { [string]: boolean }
export type Target<T> = {
	name: string,
	current: () -> Set?,
	publication: (string, Set) -> (T?, number?),
	resolved: (string, string, number, T) -> boolean,
	proof: (string) -> string,
}
export type Policy<T> = {
	keep: number,
	history: string,
	valid: (string) -> boolean,
	legacy: () -> Set,
	pinned: () -> Set,
	directories: { string },
	identify: (string, string) -> (string?, string?),
	targets: { Target<T> },
}

function Retention.entries(path: string): { fs.DirectoryEntry }
	if not fs.exists(path) then
		return {}
	end
	assert(fs.type(path) == "dir", "expected a directory at " .. path)
	return fs.listDirectory(path)
end

local function history<T>(policy: Policy<T>, root: string, completed: string?): Set
	local path = root .. "/" .. policy.history
	local recent: { string } = {}
	for id in (Files.readFile(path) or ""):gmatch("[^\r\n]+") do
		assert(policy.valid(id) and not table.find(recent, id) and #recent < policy.keep, "invalid history at " .. path)
		table.insert(recent, id)
	end
	if completed then
		assert(policy.valid(completed), "invalid completed release")
		local previous = table.find(recent, completed)
		if previous then
			table.remove(recent, previous)
		end
		table.insert(recent, 1, completed)
		recent[policy.keep + 1] = nil
		Files.writeFile(path, table.concat(recent, "\n") .. "\n")
	end
	local known: Set = if #recent < policy.keep then policy.legacy() else {}
	for _, id in recent do
		known[id] = true
	end
	return known
end

local function safePath(path: string)
	assert(path ~= "" and path:sub(1, 1) ~= "/" and not path:find("[\\:]"), "expected a relative journal directory")
	for _, part in path:split("/") do
		assert(part ~= "" and part ~= "." and part ~= "..", "invalid journal directory")
	end
end

function Retention.run<T>(
	root: string,
	policy: Policy<T>,
	dryRun: boolean,
	completed: string?
): { files: number, bytes: number }
	assert(policy.keep >= 1 and policy.keep % 1 == 0, "expected a positive retention count")
	assert(not dryRun or completed == nil, "a dry run cannot record a release")
	safePath(policy.history)
	local known = history(policy, root, completed)
	local pinned = policy.pinned()
	local groups: { [string]: { [string]: Set } } = {}
	for _, target in policy.targets do
		groups[target.name] = {}
	end
	for _, dir in policy.directories do
		safePath(dir)
		local parent = root
		for _, part in dir:split("/") do
			parent ..= "/" .. part
			assert(not fs.exists(parent) or fs.type(parent) == "dir", "unexpected journal directory " .. parent)
		end
		for _, file in Retention.entries(root .. "/" .. dir) do
			local name, id = policy.identify(dir, file.name)
			if name and id and groups[name] and policy.valid(id) then
				local sources = groups[name]
				sources[id] = sources[id] or {}
				sources[id][dir .. "/" .. file.name] = file.type == "file"
			end
		end
	end
	local deletions: { { path: string, size: number } } = {}
	for _, target in policy.targets do
		local sources = groups[target.name]
		local versions: { number } = {}
		for id in known do
			if sources[id] then
				local _, version = target.publication(id, sources[id])
				if version and not table.find(versions, version) then
					table.insert(versions, version)
				end
			end
		end
		table.sort(versions, function(a: number, b: number)
			return a > b
		end)
		local cutoff = versions[policy.keep]
		if not cutoff then
			continue
		end
		local current = target.current()
		if not current then
			continue
		end
		for id, files in sources do
			if pinned[id] or current[id] then
				continue
			end
			local publication, version = target.publication(id, files)
			if not publication or not version or version >= cutoff then
				continue
			end
			local proof = target.proof(id)
			local batch: { { path: string, size: number } } = {}
			local resolved = files[proof] == true
			for path, regular in files do
				if not regular or pinned[path] then
					resolved = false
					break
				end
				local size = fs.metadata(root .. "/" .. path).size
				if not target.resolved(id, path, size, publication) then
					resolved = false
					break
				end
				table.insert(batch, { path = path, size = size })
			end
			if resolved then
				table.sort(batch, function(a, b)
					return b.path == proof and a.path ~= proof
				end)
				table.move(batch, 1, #batch, #deletions + 1, deletions)
			end
		end
	end
	local result = { files = 0, bytes = 0 }
	for _, file in deletions do
		if not dryRun then
			fs.remove(root .. "/" .. file.path)
		end
		result.files += 1
		result.bytes += file.size
	end
	return result
end
return Retention
