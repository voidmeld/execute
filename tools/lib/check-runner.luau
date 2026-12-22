--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Files = require("./ops-files")
local Failure = require("./land-failure")
local Load = require("./host-load")
local exitCode = require("./exit-code")
local Pass = require("../../extensions/luau/pass-records")
local Runner = {}

export type Cache = {
	records: Pass.Records,
	git: (cwd: string) -> Pass.Git,
	runtime: string,
	fresh: boolean?,
}
export type Result = {
	exitcode: number,
	stdout: string,
	stderr: string,
	read timedOut: boolean?,
	read signal: string?,
}
export type Alone = (work: () -> Result) -> Result
export type Options = {
	label: string,
	log: (string) -> (),
	load: Load.Probe?,
	run: () -> Result,
	alone: Alone?,
	retry: ((Result) -> (() -> Result)?)?,
}

function Runner.host(
	root: string,
	runtime: string,
	capture: ({ string }, process.ProcessRunOptions?) -> process.ProcessResult,
	fresh: boolean?
): Cache
	assert(root:sub(1, 1) == "/" and runtime ~= "", "supply a shared absolute pass directory and runtime identity")
	local store: Pass.Store = {
		read = Files.readFile,
		write = function(path, value)
			fs.createDirectory(assert(path:match("^(.+)/[^/]+$")), { makeParents = true })
			Files.writeFile(path, value)
		end,
		list = function(directory)
			local entries: { Pass.Listed } = {}
			if fs.exists(directory) then
				for _, entry in fs.listDirectory(directory) do
					local path = directory .. "/" .. entry.name
					local ok, metadata = pcall(fs.metadata, path)
					if ok then
						table.insert(entries, {
							name = entry.name,
							directory = entry.type == "dir",
							modified = metadata.modified:toSeconds(),
						})
					else
						assert(not fs.exists(path), tostring(metadata))
					end
				end
			end
			return entries
		end,
		remove = function(path)
			local ok, problem = pcall(function()
				if fs.type(path) == "dir" then
					fs.removeDirectory(path, { recursive = true })
				else
					fs.remove(path)
				end
			end)
			assert(ok or not fs.exists(path), tostring(problem))
		end,
	}
	return {
		records = { store = store, root = root, keepSeconds = 2 * 24 * 3600 },
		runtime = runtime,
		fresh = fresh,
		git = function(cwd)
			return function(args: { string })
				local result = capture({ "git", table.unpack(args) }, { cwd = cwd })
				return result.ok, result.stdout
			end
		end,
	}
end

local function key(name: string): string
	assert(name ~= "", "supply a check identity")
	if name:match("^[%w][%w_%.%-]*$") and not name:match("^encoded%-") and #name <= 180 then
		return name
	end
	return "encoded-" .. Files.sha256(name)
end

function Runner.plan(cache: Cache?, cwd: string, names: { string })
	local git = if cache then cache.git(cwd) else nil
	local tree = if cache and git then Pass.key(git, cache.fresh == true) else nil
	local pending: { string } = {}
	local hits: { string } = {}
	for _, name in names do
		if tree and cache and Pass.hit(cache.records, tree, key(name), cache.runtime) then
			table.insert(hits, name)
		else
			table.insert(pending, name)
		end
	end
	local function passed(completed: { string })
		if tree and cache and git and Pass.key(git, false) == tree then
			for _, name in completed do
				assert(table.find(pending, name), "unexpected passing check " .. name)
				Pass.record(cache.records, tree, key(name), cache.runtime)
			end
		end
	end
	return { tree = tree, pending = pending, hits = hits, passed = passed }
end

function Runner.detail(result: Result): string
	local out = if result.stderr == ""
		then result.stdout
		elseif result.stdout == "" then result.stderr
		else result.stdout .. "\n" .. result.stderr
	return if result.timedOut
		then "timed out\n" .. out
		elseif result.signal then ("ended by signal %s\n"):format(result.signal) .. out
		else out
end

function Runner.retryable(result: Result): boolean
	local detail = Runner.detail(result)
	if #Failure.names(detail).cases > 0 then
		return false
	end
	local timeout, limit = result.timedOut == true or result.exitcode == 124, false
	for line in detail:lower():gmatch("[^\r\n]+") do
		local diagnostic = line:match("typeerror:%s*(.*)$")
			or line:match("^%s*new error:%s*(.*)$")
			or line:match("^%s*(code is too complex to typecheck[%.!%s]*)$")
		if diagnostic then
			if
				diagnostic:match("^code is too complex to typecheck[%.!%s]*$")
				or diagnostic:match(
					"^code is too complex to typecheck! consider simplifying the code around this area[%.%s]*$"
				)
				or diagnostic:match("^typechecking exceeded the time limit[%.!%s]*$")
				or diagnostic:match("^typechecking timed out[%.!%s]*$")
				or diagnostic:match("^typecheck time limit exceeded[%.!%s]*$")
				or diagnostic:match("^typechecker time limit exceeded[%.!%s]*$")
			then
				limit = true
			else
				return false
			end
		elseif
			line:match("^%s*timed out%s*$")
			or line:match("^%s*timeout%s*$")
			or line:match("^shard [%w_.%-]+ failed: timed out%s*$")
		then
			timeout = true
		elseif
			line:find("error:")
			or line:find("failed")
			or line:find("retry once alone:", 1, true)
			or line:find("exception:")
			or line:find("failure:")
			or line:find("assertion")
			or line:find("✗")
			or line:match("^%s*fail%f[%W]")
			or line:match("^%s*case ")
			or line:find("expected .- to ")
		then
			return false
		end
	end
	return timeout or limit
end

function Runner.run(options: Options): Result
	local function attempt(work: () -> Result): (Result, boolean)
		local function sample(phase: string): boolean
			local load = if options.load then options.load() else nil
			options.log(("%s %s: %s"):format(options.label, phase, Load.describe(load)))
			return Load.high(load)
		end
		sample("start")
		local ok, result = pcall(work)
		if ok and exitCode(result) == 0 then
			return result, false
		end
		local high = sample("failure")
		if not ok then
			error(result, 0)
		end
		if result.exitcode == 0 then
			local truthful = table.clone(result)
			truthful.exitcode = exitCode(result)
			return truthful, high
		end
		return result, high
	end
	local result, high = attempt(options.run)
	if high and Runner.retryable(result) then
		local retry = if options.retry then options.retry(result) else options.run
		if retry then
			options.log("retry once alone: " .. options.label)
			local function work(): Result
				return (attempt(retry))
			end
			return if options.alone then options.alone(work) else work()
		end
	end
	return result
end

function Runner.check(
	options: Options,
	cache: Cache?,
	cwd: string,
	name: string,
	expectedTree: string?
): (Result, boolean)
	local plan = Runner.plan(cache, cwd, { name })
	if expectedTree and plan.tree then
		assert(expectedTree == plan.tree, "checkout does not match the requested tree")
	end
	if #plan.hits > 0 then
		options.log(name .. " passed on tree " .. assert(plan.tree) .. " already")
		return { exitcode = 0, stdout = "", stderr = "" }, true
	end
	local result = Runner.run(options)
	if result.exitcode == 0 then
		plan.passed(plan.pending)
	end
	return result, false
end

return Runner
