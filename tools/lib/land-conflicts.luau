--!strict
local fs = require("@std/fs")
local system = require("@std/system")
local Files = require("./ops-files")
local json = require("@std/json")
local process = require("@std/process")

local Conflicts = {}
export type Policy = {
	backlog: string?,
	timing: string?,
	evidenceDir: string?,
	timingPath: ((string) -> string)?,
}
type Git = (...string) -> string
type Stages = { [string]: string }

local function unionHunks(path: string, merged: process.ProcessResult, width: number): string
	local first, divider, last = string.rep("<", width), string.rep("=", width), string.rep(">", width)
	local lines: { string } = {}
	local seen: { [string]: boolean }? = nil
	local conflicts = 0
	for _, line in merged.stdout:split("\n") do
		local prefix = line:sub(1, width)
		if prefix == first then
			conflicts += 1
			seen = {}
		elseif prefix == last then
			seen = nil
		elseif line ~= divider and (not seen or not seen[line]) then
			table.insert(lines, line)
			if seen then
				seen[line] = true
			end
		end
	end
	assert(not seen and merged.exitcode == math.min(conflicts, 127), "merge " .. path .. ": " .. merged.stderr)
	return table.concat(lines, "\n")
end

local function resolveBacklog(
	path: string,
	cwd: string,
	run: ({ string }) -> process.ProcessResult,
	git: Git,
	stages: Stages
)
	local ours, theirs = stages["2"], stages["3"]
	if ours and theirs then
		local scratch = tostring(system.tmpdir()) .. "/execute-merge-" .. Files.unique()
		fs.createDirectory(scratch)
		local ok, result = pcall(function()
			local width = 7
			for stage, name in { "base", "ours", "theirs" } do
				local blob = stages[tostring(stage)]
				local bytes = if blob then git("cat-file", "blob", blob) else ""
				for marks in bytes:gmatch("[<=>]+") do
					width = math.max(width, #marks + 1)
				end
				fs.writeStringToFile(scratch .. "/" .. name, bytes)
			end
			local merged = run({
				"git",
				"-c",
				"merge.conflictStyle=merge",
				"merge-file",
				"--stdout",
				"--marker-size=" .. width,
				scratch .. "/ours",
				scratch .. "/base",
				scratch .. "/theirs",
			})
			return unionHunks(path, merged, width)
		end)
		fs.removeDirectory(scratch, { recursive = true })
		assert(ok, tostring(result))
		fs.writeStringToFile(cwd .. "/" .. path, result)
	else
		git("checkout", if ours then "--ours" else "--theirs", "--", path)
	end
	git("add", "--", path)
end

local function pathSet(output: string): { [string]: boolean }
	local paths: { [string]: boolean } = {}
	for path in output:gmatch("[^%z]+") do
		paths[path] = true
	end
	return paths
end

local function resolveWeights(
	path: string,
	timingPath: ((string) -> string)?,
	cwd: string,
	git: Git,
	stages: Stages,
	onto: string
)
	local function record(blob: string?): json.Object
		if not blob then
			return json.object({})
		end
		return assert(json.asObject(json.deserialize(git("cat-file", "blob", blob))), "expected an object in " .. path)
	end
	local upstream = record(stages["2"])
	local files: json.Object = {}
	local tracked = pathSet(git("ls-files", "-z"))
	for locator, seconds in json.asObject(upstream.files) or {} do
		if
			type(locator) == "string"
			and type(seconds) == "number"
			and seconds >= 0
			and tracked[if timingPath then timingPath(locator) else locator]
		then
			files[locator] = seconds
		end
	end
	local added = pathSet(git("diff", "--cached", "--name-only", "--diff-filter=A", "--no-renames", "-z", onto, "--"))
	for locator, seconds in json.asObject(record(stages["3"]).files) or {} do
		if
			type(locator) == "string"
			and type(seconds) == "number"
			and seconds >= 0
			and added[if timingPath then timingPath(locator) else locator]
		then
			files[locator] = seconds
		end
	end
	if not stages["2"] and next(files) == nil then
		git("rm", "--", path)
	else
		upstream.files = json.object(files)
		fs.writeStringToFile(cwd .. "/" .. path, json.serialize(upstream) .. "\n")
		git("add", "--", path)
	end
end

function Conflicts.resolve(
	policy: Policy,
	cwd: string,
	run: ({ string }) -> process.ProcessResult,
	onto: string
): boolean
	local function git(...: string): string
		local result = run({ "git", ... })
		assert(result.ok, result.stderr)
		return result.stdout
	end
	local conflicts: { [string]: Stages } = {}
	for entry in git("ls-files", "--unmerged", "-z"):gmatch("([^%z]+)%z") do
		local mode, blob, stage, path = entry:match("^(%d+) (%x+) ([123])\t(.+)$")
		assert(path, "invalid index entry: " .. entry)
		local evidence = policy.evidenceDir
		if path ~= policy.backlog and path ~= policy.timing then
			assert(
				evidence
					and path:sub(1, #evidence + 1) == evidence .. "/"
					and run({ "git", "check-ignore", "--no-index", "-q", "--", path }).ok,
				"rebase conflict in " .. path
			)
		end
		if path == policy.backlog or path == policy.timing then
			assert(mode == "100644" or mode == "100755", "expected a regular file at " .. path)
		end
		local stages = conflicts[path] or {}
		stages[assert(stage)] = assert(blob)
		conflicts[path] = stages
	end
	for path, stages in conflicts do
		if path == policy.backlog then
			resolveBacklog(path, cwd, run, git, stages)
		elseif path == policy.timing then
			resolveWeights(path, policy.timingPath, cwd, git, stages, onto)
		else
			git("--literal-pathspecs", "rm", "-f", "--", path)
		end
	end
	return next(conflicts) ~= nil
end

return Conflicts
