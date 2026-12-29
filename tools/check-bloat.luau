--!strict
local BloatCheck = require("./lib/bloat-check")
local Command = require("./lib/command-result")
local Files = require("./lib/ops-files")
local fs = require("@std/fs")
local json = require("@std/json")
local luau = require("@lute/luau")
local process = require("@std/process")

local path = process.args[2] or "tools/bloat.policy"
if #process.args > 2 or path:sub(1, 1) == "-" then
	error("usage: lute run <execute>/tools/check-bloat.luau [policy file]", 0)
end
local loaded, policy = pcall(function(): BloatCheck.Policy
	assert(fs.exists(path), "missing policy file")
	local value: unknown = luau.load(luau.compile(fs.readFileToString(path)), "@" .. path, {})()
	return BloatCheck.policy(value)
end)
if not loaded then
	error(`{path}: {tostring(policy)}`, 0)
end

local function git(args: { string }): string
	local result = process.run(args)
	assert(Command.passed(result), result.stderr)
	return result.stdout
end

local function decodeCache(raw: string): (BloatCheck.Cache?, number)
	local function arr(v: unknown): { unknown }
		assert(type(v) == "table")
		local out: { unknown } = {}
		for i, item in v do
			assert(i == #out + 1)
			table.insert(out, item)
		end
		return out
	end
	local ok, parsed, count = pcall(function(): (BloatCheck.Cache, number)
		local root = arr(json.deserialize(raw))
		local policyHash, entries: { [string]: BloatCheck.CachedFile } = root[2], {}
		assert(root[1] == 1 and type(policyHash) == "string" and (#root - 2) % 4 == 0)
		for i = 3, #root, 4 do
			local file, key, lines, list = root[i], root[i + 1], root[i + 2], arr(root[i + 3])
			assert(
				type(file) == "string"
					and type(key) == "string"
					and type(lines) == "number"
					and lines >= -1
					and lines % 1 == 0
			)
			local found: { BloatCheck.Finding } = {}
			for _, rawItem in list do
				assert(type(rawItem) == "string")
				local l, r, d = rawItem:match("^(%d+)\t([^\t]+)\t(.+)$")
				local line = assert(tonumber(l))
				assert(line >= 1 and r and d)
				table.insert(found, { path = file, line = line, rule = r, detail = d })
			end
			entries[file] = { key = key, binary = lines < 0, lines = math.max(0, lines), findings = found }
		end
		return { policy = policyHash, entries = entries }, (#root - 2) / 4
	end)
	return if ok then parsed else nil, if ok then count else 0
end

local dirty: { [string]: boolean }, paths: { string }, keys: { [string]: string }, seen: { [string]: boolean } =
	{}, {}, {}, {}
for file in git({ "git", "diff-files", "--name-only", "-z" }):gmatch("[^%z]+") do
	dirty[file] = true
end
local function addFile(file: string, blob: string?)
	if not seen[file] then
		seen[file] = true
		local ok, meta = pcall(fs.metadata, file)
		if ok and meta.type == "file" then
			table.insert(paths, file)
			keys[file] = if blob and not dirty[file] then `b:{blob}:{meta.size}` else `s:{meta.size}:{meta.modified}`
		end
	end
end
for entry in git({ "git", "ls-files", "-z", "--stage" }):gmatch("[^%z]+") do
	local mode, sha, stage, file = entry:match("^(%d+) (%x+) (%d)\t(.+)$")
	if file then
		addFile(file, if (mode == "100644" or mode == "100755") and stage == "0" then sha else nil)
	end
end
for file in git({ "git", "ls-files", "-z", "--others", "--exclude-standard" }):gmatch("[^%z]+") do
	addFile(file, nil)
end

local gitDir = if process.env.EXECUTE_BLOAT_FRESH == "1"
	then nil
	else git({ "git", "rev-parse", "--git-dir" }):match("^%s*(.-)%s*$")
local cachePath = if gitDir and gitDir ~= "" then gitDir .. "/execute-bloat-cache.json" else nil
local prior, priorCount = decodeCache((if cachePath then Files.readFile(cachePath) else nil) or "")
local reads, nextCount = 0, 0
local report, nextCache = BloatCheck.auditCached(policy, paths, function(file)
	reads += 1
	return fs.readFileToString(file)
end, function(file)
	return keys[file]
end, prior)
for _ in nextCache.entries do
	nextCount += 1
end
if cachePath and (prior == nil or prior.policy ~= nextCache.policy or reads > 0 or priorCount ~= nextCount) then
	local payload: { json.Value } = { 1, nextCache.policy }
	for file, e in nextCache.entries do
		local found: { json.Value } = {}
		for _, f in e.findings do
			found[#found + 1] = `{f.line}\t{f.rule}\t{f.detail}`
		end
		local n = #payload
		payload[n + 1], payload[n + 2], payload[n + 3], payload[n + 4] =
			file, e.key, if e.binary then -1 else e.lines, found
	end
	pcall(Files.writeFile, cachePath, json.serialize(payload))
end

for _, tree in report.trees do
	print(`tree {tree.path} {tree.lines}/{tree.ceiling}`)
end
for _, finding in report.findings do
	print(`{finding.path}:{finding.line}: {finding.rule} {finding.detail}`)
end
if #report.findings > 0 then
	print(`Fix the findings, then rerun: lute run {process.args[1]} {path}`)
	process.exit(1)
end
print(`check-bloat: ok ({report.files} files, {report.lines} lines)`)
