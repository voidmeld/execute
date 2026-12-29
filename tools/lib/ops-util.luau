--!strict
local fs = require("@std/fs")
local json = require("@std/json")
local Command = require("./command-result")
local process = require("@std/process")
type Run = typeof(process.run)
local Ops = { LANE_NAME = "^[%w][%w_%.%-]*$" }
function Ops.sortedKeys<T>(map: { read [string]: T }): { string }
	local keys: { string } = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end
function Ops.matches(text: string, pattern: string): { string }
	local found: { string } = {}
	for match in text:gmatch(pattern) do
		table.insert(found, match)
	end
	return found
end
function Ops.addUnique<T>(list: { T }, value: T)
	if not table.find(list, value) then
		table.insert(list, value)
	end
end
function Ops.removeFile(path: string)
	local removed, problem = pcall(fs.remove, path)
	assert(removed or not fs.exists(path), tostring(problem))
end
function Ops.flags(args: { string }, usage: string, allowed: { [string]: boolean })
	local index = 1
	return function(): (string?, string)
		index += 1
		if index > #args then
			return nil, ""
		end
		local key, value = args[index]:match("^%-%-(%l+)=(.+)$")
		if not key or not value or not allowed[key] then
			error(usage, 0)
		end
		return key, value
	end
end
function Ops.gitRun(run: Run, cwd: string, ...: string): string
	local result = run({ "git", ... }, { cwd = cwd })
	assert(Command.passed(result), result.stderr)
	return (result.stdout:gsub("%s+$", ""))
end
function Ops.gitLines(run: Run, cwd: string, ...: string): { string }
	return Ops.matches(Ops.gitRun(run, cwd, ...), "[^\r\n]+")
end
function Ops.gitRev(run: Run, cwd: string, ref: string): string
	return Ops.gitRun(run, cwd, "rev-parse", "--verify", ref)
end
function Ops.isClean(run: Run, cwd: string): boolean
	return Ops.gitRun(run, cwd, "status", "--porcelain") == ""
end
function Ops.listMatching(list: (string) -> { string }, root: string, pattern: string): { string }
	local matches: { string } = {}
	for _, name in list(root) do
		if name:match(pattern) then
			table.insert(matches, name)
		end
	end
	table.sort(matches)
	return matches
end
function Ops.readJson(read: (string) -> string?, path: string): unknown
	local raw = read(path)
	return if raw then json.deserialize(raw) else nil
end
function Ops.writeJson(write: (string, string) -> (), path: string, value: json.Value)
	write(path, json.serialize(value))
end
function Ops.parallelRun<T, R>(items: { T }, work: (T) -> R, spawn: (() -> ()) -> (), wait: () -> ()): { R }
	local remaining = #items
	local results: { R } = {}
	local errors: { [number]: string } = {}
	for index, item in items do
		spawn(function()
			local ok, result = pcall(work, item)
			if ok then
				results[index] = result
			else
				errors[index] = tostring(result)
			end
			remaining -= 1
		end)
	end
	while remaining > 0 do
		wait()
	end
	for index in items do
		if errors[index] then
			error(errors[index], 0)
		end
	end
	return results
end
return Ops
