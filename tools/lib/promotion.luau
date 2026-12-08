--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")

local Promotion = {}

export type Result = { exitcode: number, stdout: string, stderr: string }
export type Outcome = { ok: boolean, lines: { string } }
export type Beat = { pid: number, at: number, phase: string, budget: number }
export type Sequence = {
	channels: { string },
	source: string,
	commit: (string) -> boolean,
	primary: () -> boolean,
	dirty: () -> boolean,
	head: () -> string,
	remote: () -> (string?, string?),
	contains: ((ancestor: string, descendant: string) -> boolean)?,
	stage: (channel: string) -> Outcome,
	published: (channel: string) -> boolean,
	admit: ((channel: string) -> string?)?,
	held: (channel: string, problem: string, detail: string?) -> string,
	log: (line: string) -> (),
}
export type Supervision = {
	stopPath: string,
	beatPath: string,
	budget: number,
	env: { [string]: string },
	timeout: number?,
	terminate: boolean,
	run: (command: { string }, options: process.ProcessRunOptions) -> Result,
	killTree: (pid: number) -> (),
	interrupted: (code: number) -> (),
}
export type ReadHost = {
	label: string,
	clock: () -> number,
	wait: () -> (),
	log: (line: string) -> (),
	stallSeconds: number,
	attempts: number,
}
export type CheckoutHost = {
	listing: () -> string,
	modified: (path: string) -> number?,
	remove: (path: string) -> boolean,
	prune: () -> (),
}
export type SourceEntry = { kind: "blob" | "missing" | "other", bytes: string? }
export type Contains = (ancestor: string, descendant: string) -> boolean

function Promotion.onRemote(source: string, remote: string?, contains: Contains?): boolean
	return remote == source or (remote ~= nil and contains ~= nil and contains(source, remote))
end

function Promotion.pinnedRemote(
	source: string,
	remote: () -> (string?, string?),
	contains: Contains?
): () -> (string?, string?)
	return function(): (string?, string?)
		local current, problem = remote()
		if current == nil then
			return nil, problem
		end
		return if Promotion.onRemote(source, current, contains) then source else current, nil
	end
end

function Promotion.sequence(spec: Sequence): Outcome
	local lines: { string } = {}
	local function held(channel: string, problem: string, detail: string?): Outcome
		local line = spec.held(channel, problem, detail)
		table.insert(lines, line)
		spec.log(line)
		return { ok = false, lines = lines }
	end
	local first = spec.channels[1]
	if not spec.primary() or spec.dirty() or not spec.commit(spec.source) then
		return held(first, "clean_primary_source_required")
	end
	for _, channel in spec.channels do
		spec.log("ship: sequence START source-check " .. channel .. " source=" .. spec.source)
		local remote, problem = spec.remote()
		if spec.head() ~= spec.source or spec.dirty() or not Promotion.onRemote(spec.source, remote, spec.contains) then
			return held(channel, "sequence_source_changed", problem or spec.source)
		end
		local refusal = if spec.admit then spec.admit(channel) else nil
		if refusal then
			return held(channel, "sequence_not_admitted", refusal)
		end
		spec.log("ship: sequence START " .. channel .. " source=" .. spec.source)
		local outcome = spec.stage(channel)
		table.move(outcome.lines, 1, #outcome.lines, #lines + 1, lines)
		if not outcome.ok then
			return { ok = false, lines = lines }
		end
		if not spec.published(channel) then
			return held(channel, "sequence_publication_unproven", spec.source)
		end
	end
	return { ok = true, lines = lines }
end

function Promotion.encodeBeat(beat: Beat): string
	return ("%d %d %d %s"):format(beat.pid, beat.at, beat.budget, beat.phase)
end

function Promotion.decodeBeat(bytes: string?): Beat?
	if bytes == nil then
		return nil
	end
	local pid, at, budget, phase = bytes:match("^(%d+) (%d+) (%d+) (.+)$")
	local pidNumber, atNumber, budgetNumber = tonumber(pid), tonumber(at), tonumber(budget)
	if pidNumber == nil or atNumber == nil or budgetNumber == nil or phase == nil then
		return nil
	end
	return { pid = pidNumber, at = atNumber, phase = phase, budget = budgetNumber }
end

function Promotion.stalled(beat: Beat?, now: number): string?
	if beat == nil or now - beat.at <= beat.budget then
		return nil
	end
	return ("phase=%q silent for %ds (limit %ds)"):format(beat.phase, now - beat.at, beat.budget)
end

local function removeIfPresent(path: string)
	if fs.exists(path) then
		fs.remove(path)
	end
end

function Promotion.supervise(command: { string }, supervision: Supervision): (Result, string?)
	local parent = supervision.stopPath:match("^(.*)/[^/]+$")
	if parent ~= nil then
		fs.createDirectory(parent, { makeParents = true })
	end
	removeIfPresent(supervision.stopPath)
	removeIfPresent(supervision.beatPath)
	local stopping = false
	local function stop(code: number)
		if stopping then
			return
		end
		stopping = true
		removeIfPresent(supervision.stopPath)
		supervision.interrupted(code)
		process.exit(code)
	end
	local interrupt = process.onSignal("SIGINT", function()
		stop(130)
	end)
	local terminate = if supervision.terminate
		then process.onSignal("SIGTERM", function()
			stop(143)
		end)
		else nil
	local latest: Beat = { pid = 0, at = os.time(), phase = "stage start", budget = supervision.budget }
	local state: { stalled: string? } = { stalled = nil }
	local watcher = task.spawn(function()
		local polled = os.clock()
		while true do
			if fs.exists(supervision.stopPath) then
				stop(143)
			end
			if state.stalled == nil and os.clock() - polled >= 2 then
				polled = os.clock()
				local beat = Promotion.decodeBeat(
					if fs.exists(supervision.beatPath) then fs.readFileToString(supervision.beatPath) else nil
				)
				if beat ~= nil then
					latest = beat
				end
				state.stalled = Promotion.stalled(latest, os.time())
				if state.stalled ~= nil and latest.pid > 0 then
					pcall(supervision.killTree, latest.pid)
				end
			end
			task.wait(0.05)
		end
	end)
	local options: process.ProcessRunOptions =
		{ stdio = "inherit", timeout = supervision.timeout, env = supervision.env }
	local ok, result = pcall(supervision.run, command, options)
	task.cancel(watcher)
	interrupt:close()
	if terminate ~= nil then
		terminate:close()
	end
	removeIfPresent(supervision.stopPath)
	removeIfPresent(supervision.beatPath)
	if not ok then
		error(tostring(result), 0)
	end
	return result, state.stalled
end

function Promotion.boundedRead(read: (string) -> string?, path: string, host: ReadHost): string?
	for attempt = 1, host.attempts do
		local state: { done: boolean, value: string?, problem: string? } = { done = false, value = nil, problem = nil }
		task.spawn(function()
			local ok, value = pcall(read, path)
			if ok then
				state.value = value
			else
				state.problem = tostring(value)
			end
			state.done = true
		end)
		local started = host.clock()
		while not state.done and host.clock() - started < host.stallSeconds do
			host.wait()
		end
		if state.done then
			if state.problem ~= nil then
				error(state.problem, 0)
			end
			return state.value
		end
		host.log(
			("%s: read RETRY attempt=%d/%d path=%s returned nothing for %ds"):format(
				host.label,
				attempt,
				host.attempts,
				path,
				host.stallSeconds
			)
		)
	end
	error(
		("%s_read_stalled: reading %s returned nothing in %d attempts of %ds; rerun the same %s command"):format(
			host.label,
			path,
			host.attempts,
			host.stallSeconds,
			host.label
		),
		0
	)
end

function Promotion.parallel(commands: { { string } }, run: ({ string }) -> Result): { Result }
	local results: { Result } = {}
	local finished = 0
	for index, command in commands do
		task.spawn(function()
			local ok, result = pcall(run, command)
			results[index] = if ok then result else { exitcode = 127, stdout = "", stderr = tostring(result) }
			finished += 1
		end)
	end
	while finished < #commands do
		task.wait(0.05)
	end
	return results
end

local function commitName(value: string): boolean
	return #value == 40 and value:match("^[0-9a-f]+$") ~= nil
end

function Promotion.staleCheckouts(
	listing: string,
	prefix: string,
	keep: string,
	modified: (path: string) -> number?
): { string }
	local found: { string } = {}
	for line in listing:gmatch("[^\r\n]+") do
		local path = line:match("^worktree (.+)$")
		if path ~= nil and path:sub(1, #prefix) == prefix then
			local name = path:sub(#prefix + 1)
			if commitName(name) and name ~= keep then
				table.insert(found, path)
			end
		end
	end
	local times: { [string]: number } = {}
	for _, path in found do
		times[path] = modified(path) or 0
	end
	table.sort(found, function(left: string, right: string): boolean
		local leftTime, rightTime = times[left] or 0, times[right] or 0
		if leftTime ~= rightTime then
			return leftTime > rightTime
		end
		return left < right
	end)
	table.remove(found, 1)
	return found
end

function Promotion.pruneCheckouts(host: CheckoutHost, prefix: string, keep: string): { string }
	local removed: { string } = {}
	if not commitName(keep) then
		return removed
	end
	for _, path in Promotion.staleCheckouts(host.listing(), prefix, keep, host.modified) do
		if host.remove(path) then
			table.insert(removed, path)
		end
	end
	if #removed > 0 then
		host.prune()
	end
	return removed
end

function Promotion.sourceEntries(output: string, count: number): { SourceEntry }?
	local entries: { SourceEntry } = {}
	local position = 1
	for _ = 1, count do
		local lineEnd = output:find("\n", position, true)
		if lineEnd == nil then
			return nil
		end
		local header = output:sub(position, lineEnd - 1)
		position = lineEnd + 1
		if header:sub(-8) == " missing" or header:sub(-10) == " ambiguous" then
			local missing: SourceEntry = { kind = "missing" }
			table.insert(entries, missing)
		else
			local kind, size = header:match("^%x+ (%a+) (%d+)$")
			local length = tonumber(size)
			if kind == nil or length == nil or position + length > #output + 1 then
				return nil
			end
			local bytes = output:sub(position, position + length - 1)
			position += length
			if output:sub(position, position) ~= "\n" then
				return nil
			end
			position += 1
			local found: SourceEntry = if kind == "blob" then { kind = "blob", bytes = bytes } else { kind = "other" }
			table.insert(entries, found)
		end
	end
	return if position == #output + 1 then entries else nil
end

function Promotion.resolveLfs(bytes: string, readObject: (oid: string) -> string?, sha256: (string) -> string): string
	local prefix = "version https://git-lfs.github.com/spec/"
	if bytes:sub(1, #prefix) ~= prefix then
		return bytes
	end
	local oid, size =
		bytes:match("^version https://git%-lfs%.github%.com/spec/v1\noid sha256:([a-f0-9]+)\nsize (%d+)\n?$")
	assert(oid ~= nil and #oid == 64 and size ~= nil, "source LFS pointer is malformed")
	local object = readObject(oid)
	assert(object ~= nil, "source LFS object is unavailable locally: " .. oid)
	assert(#object == tonumber(size) and sha256(object) == oid, "source LFS object does not match its pointer: " .. oid)
	return object
end

return Promotion
