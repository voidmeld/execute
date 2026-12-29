--!strict
local Command = require("./command-result")
local Lock = require("./land-lock")
local fs = require("@std/fs")
local process = require("@std/process")

export type Result = Command.Ended & { read stdout: string, read stderr: string }
export type Counts = { [string]: number }
export type Growth = { file: string, delta: number }
export type Analysis = { finished: boolean, output: string }
export type Scope = { root: string?, targets: { string }?, ignored: { string }? }
export type BaselineOptions = {
	repo: string,
	commit: string,
	directory: string?,
	gitCommonDir: string?,
	git: string?,
	setup: ((string) -> ())?,
	run: (({ string }, string) -> Result)?,
	exists: ((string) -> boolean)?,
	remove: ((string) -> ())?,
	withLock: ((string, () -> ()) -> ())?,
}

local MARKERS = table.freeze({ "TypeError:", "SyntaxError:" })
local ATTEMPTS = 3
local Ratchet = {}

local function normalized(path: string): string
	return (path:gsub("\\", "/"))
end

local function diagnostic(line: string): boolean
	for _, marker in MARKERS do
		if line:find(marker, 1, true) then
			return true
		end
	end
	return false
end

local function relative(line: string, root: string?): string
	local text = normalized(line)
	return if root and root ~= "" then table.concat(text:split(normalized(root) .. "/")) else text
end

local function owner(line: string): string?
	local file = line:match("^(.-)%(%d+,%d+%):")
	return if file then file:match("^(.-) %[") or file else nil
end

function Ratchet.errors(output: string, scope: Scope?): Counts
	local where: Scope = scope or {}
	local selected: { [string]: boolean }? = nil
	if where.targets and #where.targets > 0 then
		local chosen: { [string]: boolean } = {}
		for _, path in where.targets do
			chosen[relative(path, where.root)] = true
		end
		selected = chosen
	end
	local seen: { [string]: boolean } = {}
	local counts: Counts = {}
	for raw in output:gmatch("[^\r\n]+") do
		local line = relative(raw, where.root)
		if seen[line] or not diagnostic(line) then
			continue
		end
		seen[line] = true
		local file = owner(line)
		local counted = file == nil or selected == nil or selected[file] == true
		for _, prefix in where.ignored or {} do
			counted = counted and not (file ~= nil and file:sub(1, #prefix) == prefix)
		end
		if counted then
			local key = file or "?"
			counts[key] = (counts[key] or 0) + 1
		end
	end
	return counts
end

function Ratchet.total(counts: Counts): number
	local total = 0
	for _, count in counts do
		total += count
	end
	return total
end

function Ratchet.growth(candidate: Counts, baseline: Counts): { Growth }
	local rows: { Growth } = {}
	for file, errors in candidate do
		local delta = errors - (baseline[file] or 0)
		if delta > 0 then
			table.insert(rows, { file = file, delta = delta })
		end
	end
	table.sort(rows, function(left: Growth, right: Growth): boolean
		return if left.delta == right.delta then left.file < right.file else left.delta > right.delta
	end)
	return rows
end

function Ratchet.fresh(output: string, root: string, baseline: string, baselineRoot: string): { string }
	local known: { [string]: boolean } = {}
	for line in baseline:gmatch("[^\r\n]+") do
		known[relative(line, baselineRoot)] = true
	end
	local lines: { string } = {}
	for line in output:gmatch("[^\r\n]+") do
		if diagnostic(line) and not known[relative(line, root)] then
			table.insert(lines, line)
		end
	end
	return lines
end

function Ratchet.analyze(run: () -> Result, log: (string) -> (), attempts: number?): Analysis
	local limit = attempts or ATTEMPTS
	assert(limit >= 1 and limit % 1 == 0, "expected a positive whole number of attempts")
	local output = ""
	for attempt = 1, limit do
		local result = run()
		local code = Command.code(result)
		output = result.stdout .. "\n" .. result.stderr
		if code == 0 or code == 1 then
			local explained = code == 0 or Ratchet.total(Ratchet.errors(output)) > 0
			return { finished = explained and ("\n" .. output):find("\n[ERROR]", 1, true) == nil, output = output }
		end
		log(("analysis: the analyzer exited %d on attempt %d of %d"):format(code, attempt, limit))
	end
	return { finished = false, output = output }
end

local function limitOf(contents: string): number?
	return tonumber(contents:match("^%s*(%d+)%s*$"))
end

function Ratchet.ceiling(count: number, contents: string, previous: string?): (boolean, string)
	local limit = limitOf(contents)
	if limit == nil then
		return false, "analysis_ceiling_invalid"
	end
	if previous ~= nil then
		local prior = limitOf(previous)
		if prior == nil then
			return false, "analysis_ceiling_previous_invalid"
		elseif limit > prior then
			return false, ("analysis_ceiling_raised:%d>%d"):format(limit, prior)
		end
	end
	return count <= limit, ("%d type or syntax errors, ceiling %d"):format(count, limit)
end

function Ratchet.needsBaseline(candidate: Counts, limit: number): boolean
	assert(limit >= 0 and limit % 1 == 0, "expected a whole number error limit")
	return limit > 0 and Ratchet.total(candidate) > 0
end

function Ratchet.withBaselineWorktree<T>(options: BaselineOptions, work: (worktree: string) -> T): T
	local commit, git = options.commit, options.git or "git"
	assert(commit ~= "" and commit:sub(1, 1) ~= "-" and not commit:find("%s"), "expected a baseline commit or ref")
	local exec: ({ string }, string) -> Result = options.run
		or function(argv, cwd): Result
			return process.run(argv, { cwd = cwd })
		end
	local common = options.gitCommonDir
	if not options.directory and not common then
		local found = exec({ git, "rev-parse", "--path-format=absolute", "--git-common-dir" }, options.repo)
		assert(Command.passed(found), "git-common-dir: " .. found.stderr .. found.stdout)
		common = found.stdout:match("^%s*(.-)%s*$")
	end
	local rawTarget = options.directory
		or (
			assert(common and common ~= "" and common, "cannot resolve git common directory")
			.. "/execute-ratchet-baseline"
		)
	local target, output: { value: T }? = normalized(rawTarget):gsub("/+$", ""), nil
	local function run()
		local ready = (options.exists or fs.exists)(target .. "/.git")
			and Command.passed(exec({ git, "checkout", "--detach", "--force", commit }, target))
			and Command.passed(exec({ git, "clean", "-fd" }, target))
		if not ready then
			if options.remove then
				options.remove(target)
			elseif fs.exists(target) then
				fs.removeDirectory(target, { recursive = true })
			end
			exec({ git, "worktree", "prune" }, options.repo)
			local added = exec({ git, "worktree", "add", "--detach", "--force", target, commit }, options.repo)
			assert(Command.passed(added), "baseline worktree add: " .. added.stderr .. added.stdout)
		end
		if options.setup then
			options.setup(target)
		end
		output = { value = work(target) }
	end
	if options.withLock then
		options.withLock(target .. ".lock", run)
	else
		Lock.with(target .. ".lock", "ratchet-baseline", function()
			run()
			return true
		end)
	end
	return assert(output).value
end

return table.freeze(Ratchet)
