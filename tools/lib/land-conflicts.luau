--!strict
local fs = require("@std/fs")
local system = require("@std/system")
local Files = require("./ops-files")
local Command = require("./command-result")
local process = require("@std/process")

local Conflicts = {}
export type Policy = {
	backlog: string?,
	evidenceDir: string?,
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
	assert(not seen and Command.code(merged) == math.min(conflicts, 127), "merge " .. path .. ": " .. merged.stderr)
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

function Conflicts.resolve(policy: Policy, cwd: string, run: ({ string }) -> process.ProcessResult): boolean
	local function git(...: string): string
		local result = run({ "git", ... })
		assert(Command.passed(result), result.stderr)
		return result.stdout
	end
	local conflicts: { [string]: Stages } = {}
	for entry in git("ls-files", "--unmerged", "-z"):gmatch("([^%z]+)%z") do
		local mode, blob, stage, path = entry:match("^(%d+) (%x+) ([123])\t(.+)$")
		assert(path, "invalid index entry: " .. entry)
		local evidence = policy.evidenceDir
		if path ~= policy.backlog then
			assert(
				evidence
					and path:sub(1, #evidence + 1) == evidence .. "/"
					and Command.passed(run({ "git", "check-ignore", "--no-index", "-q", "--", path })),
				"rebase conflict in " .. path
			)
		end
		if path == policy.backlog then
			assert(mode == "100644" or mode == "100755", "expected a regular file at " .. path)
		end
		local stages = conflicts[path] or {}
		stages[assert(stage)] = assert(blob)
		conflicts[path] = stages
	end
	for path, stages in conflicts do
		if path == policy.backlog then
			resolveBacklog(path, cwd, run, git, stages)
		else
			git("--literal-pathspecs", "rm", "-f", "--", path)
		end
	end
	return next(conflicts) ~= nil
end

return Conflicts
