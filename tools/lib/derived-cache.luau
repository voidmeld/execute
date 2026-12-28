--!strict
local Command = require("./command-result")
local PlaceJobs = require("../../extensions/roblox/place-jobs")

export type Unit = {
	key: string,
	outputs: { string },
	commands: { { string } },
	seed: string?,
	directory: string?,
}
export type Input = { path: string, digest: string }
export type Entry = { name: string, modified: number }
export type Host = {
	read: (path: string) -> string?,
	write: (path: string, contents: string) -> (),
	exists: (path: string) -> boolean,
	list: (directory: string) -> { Entry },
	copy: (from: string, to: string) -> (),
	move: (from: string, to: string) -> (),
	remove: (path: string) -> (),
	run: (command: { string }) -> Command.Ended & { read stdout: string, read stderr: string },
	unique: () -> string,
}
export type Mode = "ensure" | "check" | "rebuild"
export type Cache = { stamps: string, root: string, keep: number, limit: number, share: boolean? }
export type Status = "current" | "restored" | "built" | "stale" | "failed"
export type Outcome = { key: string, status: Status, detail: string }

local STAGING = ".staging."
local FAILURE_LINES = 12
local Derived = {}

function Derived.digest(unit: Unit, inputs: { Input }, tools: { string }, hash: (string) -> string): string
	local parts: { string } = { "unit", unit.key, unit.seed or "", unit.directory or "" }
	local function add(name: string, values: { string })
		table.insert(parts, name .. " " .. #values)
		table.move(values, 1, #values, #parts + 1, parts)
	end
	add("outputs", unit.outputs)
	for _, command in unit.commands do
		add("command", command)
	end
	add("tools", tools)
	local rows: { string } = {}
	for _, input in inputs do
		table.insert(rows, input.path .. "\0" .. input.digest)
	end
	table.sort(rows)
	add("inputs", rows)
	for index, part in parts do
		parts[index] = #part .. ":" .. part
	end
	return hash(table.concat(parts, "\n"))
end

local function stampPath(cache: Cache, unit: Unit): string
	return cache.stamps .. "/" .. unit.key .. ".stamp"
end

local function entryPath(cache: Cache, unit: Unit, digest: string): string
	return cache.root .. "/" .. unit.key .. "-" .. digest
end

local function remove(host: Host, path: string)
	if host.exists(path) then
		host.remove(path)
	end
end

local function complete(host: Host, paths: { string }): boolean
	for _, path in paths do
		if not host.exists(path) then
			return false
		end
	end
	return true
end

function Derived.current(host: Host, cache: Cache, unit: Unit, digest: string): boolean
	if host.read(stampPath(cache, unit)) ~= digest or not complete(host, unit.outputs) then
		return false
	end
	local directory = unit.directory
	if directory == nil then
		return true
	end
	local known: { [string]: boolean } = {}
	for _, output in unit.outputs do
		known[output] = true
	end
	for _, entry in host.list(directory) do
		if not known[directory .. "/" .. entry.name] then
			return false
		end
	end
	return true
end

local function discard(host: Host, cache: Cache, unit: Unit)
	remove(host, stampPath(cache, unit))
	if unit.directory then
		remove(host, unit.directory)
	end
	for _, output in unit.outputs do
		remove(host, output)
	end
end

local function cached(cache: Cache, unit: Unit, digest: string): { string }
	local paths: { string } = {}
	for index in unit.outputs do
		table.insert(paths, ("%s/%d"):format(entryPath(cache, unit, digest), index))
	end
	return paths
end

local function restore(host: Host, cache: Cache, unit: Unit, digest: string): boolean
	local paths = cached(cache, unit, digest)
	if not complete(host, paths) then
		return false
	end
	discard(host, cache, unit)
	for index, output in unit.outputs do
		host.copy(paths[index], output)
	end
	host.write(stampPath(cache, unit), digest)
	return true
end

function Derived.trim(host: Host, cache: Cache, unit: Unit): number
	assert(cache.keep >= 1 and cache.keep % 1 == 0, "expected a positive number of cache entries")
	local prefix = unit.key .. "-"
	local entries: { Entry } = {}
	for _, entry in host.list(cache.root) do
		if entry.name:sub(1, #prefix) == prefix and entry.name:sub(#prefix + 1):match("^%x+$") then
			table.insert(entries, entry)
		end
	end
	table.sort(entries, function(left: Entry, right: Entry): boolean
		return if left.modified == right.modified then left.name < right.name else left.modified > right.modified
	end)
	for index = cache.keep + 1, #entries do
		remove(host, cache.root .. "/" .. entries[index].name)
	end
	return math.max(0, #entries - cache.keep)
end

local function store(host: Host, cache: Cache, unit: Unit, digest: string)
	local final = entryPath(cache, unit, digest)
	local staging = final .. STAGING .. host.unique()
	for index, output in unit.outputs do
		host.copy(output, ("%s/%d"):format(staging, index))
	end
	remove(host, final)
	local moved, problem = pcall(host.move, staging, final)
	if not moved then
		remove(host, staging)
		assert(complete(host, cached(cache, unit, digest)), tostring(problem))
	end
	Derived.trim(host, cache, unit)
end

local function tail(text: string): string
	local lines: { string } = {}
	for line in text:gmatch("[^\r\n]+") do
		table.insert(lines, line)
	end
	return table.concat(lines, "\n", math.max(1, #lines - FAILURE_LINES + 1), #lines)
end

local function generate(host: Host, unit: Unit): string?
	local seed = unit.seed
	if seed then
		for _, output in unit.outputs do
			host.write(output, seed)
		end
	end
	for _, command in unit.commands do
		local result = host.run(command)
		if not Command.passed(result) then
			return ("%s exited %d\n%s"):format(
				table.concat(command, " "),
				Command.code(result),
				tail(result.stdout .. "\n" .. result.stderr)
			)
		end
	end
	for _, output in unit.outputs do
		local written = host.read(output)
		if written == nil or (seed ~= nil and written == seed) then
			return output .. " was not generated"
		end
	end
	return nil
end

local function ensure(host: Host, cache: Cache, mode: Mode, unit: Unit, digest: string): (Status, string)
	local label = digest:sub(1, 12)
	if mode ~= "rebuild" and Derived.current(host, cache, unit, digest) then
		return "current", label
	elseif mode == "check" then
		return "stale", label
	elseif mode == "ensure" and restore(host, cache, unit, digest) then
		return "restored", label
	end
	discard(host, cache, unit)
	local ran, failure = pcall(generate, host, unit)
	local problem = if ran then failure else tostring(failure)
	if problem ~= nil then
		discard(host, cache, unit)
		return "failed", problem
	end
	host.write(stampPath(cache, unit), digest)
	if cache.share ~= false then
		local stored, unstored = pcall(store, host, cache, unit, digest)
		if not stored then
			return "built", label .. " not cached: " .. tostring(unstored)
		end
	end
	return "built", label
end

function Derived.stage(host: Host, cache: Cache, mode: Mode, units: { Unit }, digestOf: (Unit) -> string): { Outcome }
	local outcomes: { Outcome } = {}
	local jobs = PlaceJobs.run(units, cache.limit, function(unit: Unit): Outcome
		assert(unit.key:match("^[%w][%w_%-]*$"), "expected a plain unit key: " .. unit.key)
		assert(#unit.outputs > 0, unit.key .. " names no output")
		local digest = digestOf(unit)
		assert(digest:match("^%x+$"), "expected a hexadecimal digest for " .. unit.key)
		local status, detail = ensure(host, cache, mode, unit, digest)
		return { key = unit.key, status = status, detail = detail }
	end)
	for index, job in jobs do
		outcomes[index] = if job.ok
			then job.value
			else { key = units[index].key, status = "failed", detail = job.reason }
	end
	return outcomes
end

function Derived.run(
	host: Host,
	cache: Cache,
	mode: Mode,
	stages: { { Unit } },
	digestOf: (Unit) -> string
): ({ Outcome }, boolean)
	local all: { Outcome } = {}
	local ready = true
	for _, units in stages do
		for _, outcome in Derived.stage(host, cache, mode, units, digestOf) do
			table.insert(all, outcome)
			ready = ready and outcome.status ~= "failed" and outcome.status ~= "stale"
		end
		if not ready and mode ~= "check" then
			break
		end
	end
	return all, ready
end

return table.freeze(Derived)
