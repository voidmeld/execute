--!strict
local Command = require("./command-result")
local Load = require("./host-load")
local Runner = require("./check-runner")
local Files = require("./ops-files")
local Scoped = require("../../extensions/luau/scoped-checks")
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")

local Slots = require("./ops-slots")
local Peers = {}
export type Policy = {
	helpers: { string },
	resources: { string },
	excludeTree: ((string) -> boolean)?,
	exempt: { string }?,
	checkoutArgument: string?,
	workers: { string }?,
}

type Peer = { pid: number, command: string }
export type Result = Runner.Result
type Inspect = (pid: number) -> (string?, string?)
export type Source = {
	pool: Slots.Pool?,
	processes: () -> { Peer },
	pause: (number) -> (() -> ())?,
}

type Inventory = Source & { helpers: () -> { [string]: boolean } }

function Peers.source(
	policy: Policy,
	worktrees: string,
	self: number,
	list: () -> string,
	cwd: (number) -> string?,
	inspect: Inspect,
	signal: (number, string) -> boolean,
	physicalRoot: string?
): Inventory
	local logical = worktrees:gsub("/+$", "") .. "/"
	local physical = (physicalRoot or worktrees):gsub("/+$", "") .. "/"
	local starts: { [number]: string } = {}
	local function census(): ({ Peer }, { [string]: boolean })
		local helpers: { [string]: boolean } = {}
		local parents: { [number]: number } = {}
		local commands: { [number]: string } = {}
		local owners: { [number]: string } = {}
		local stopped: { [number]: boolean } = {}
		local excludedTree: { [number]: boolean } = {}
		table.clear(starts)
		for line in list():gmatch("[^\n]+") do
			local id, parent, state, start, command =
				line:match("^%s*(%d+)%s+(%d+)%s+(%S+)%s+(%a+%s+%a+%s+%d+%s+[%d:]+%s+%d+)%s+(.+)$")
			if id and parent and state and start and command then
				local pid = assert(tonumber(id))
				parents[pid] = assert(tonumber(parent))
				stopped[pid] = state:find("[TZ]") ~= nil
				starts[pid] = start
				commands[pid] = command
				local exclude, exempt = policy.excludeTree, policy.exempt
				if (exclude and exclude(command)) or (exempt ~= nil and Scoped.matches(command, exempt)) then
					excludedTree[pid] = true
				end
			end
		end
		assert(parents[self], "could not find landing process in peer census")
		local excluded: { [number]: boolean } = {}
		local ancestor: number? = self
		while ancestor and not excluded[ancestor] do
			excluded[ancestor] = true
			ancestor = parents[ancestor]
		end
		for pid, command in commands do
			local resource = Scoped.matches(command, policy.resources)
			local helper = not resource and Scoped.matches(command, policy.helpers)
			local workers = policy.workers
			local worker = not resource and not helper and workers ~= nil and Scoped.matches(command, workers)
			if not resource and not helper and not worker then
				continue
			end
			if resource then
				owners[pid] = command
			else
				local argument = if helper and policy.checkoutArgument
					then command:match(assert(policy.checkoutArgument))
					else nil
				local path = argument or cwd(pid)
				local prefix = if path and path:sub(1, #physical) == physical then physical else logical
				if path and path:sub(1, #prefix) == prefix then
					local name = path:sub(#prefix + 1):match("^([^/]+)")
					if name then
						if helper then
							helpers[name] = true
						end
						if not excluded[pid] then
							owners[pid] = command
						end
					end
				end
			end
		end
		local peers: { Peer } = {}
		for pid in parents do
			local at: number? = pid
			local owner: string? = nil
			while at and at ~= self do
				if excludedTree[at] then
					owner = nil
					break
				end
				owner = owner or owners[at]
				at = parents[at]
			end
			if owner and at ~= self and not excluded[pid] and not stopped[pid] then
				table.insert(peers, { pid = pid, command = owner })
			end
		end
		return peers, helpers
	end
	return {
		processes = function()
			local peers = census()
			return peers
		end,
		helpers = function()
			local _, helpers = census()
			return helpers
		end,
		pause = function(pid)
			local start, state = inspect(pid)
			if not start or start ~= starts[pid] or (state and state:find("T", 1, true)) then
				return nil
			end
			if not signal(pid, "STOP") then
				assert(inspect(pid) ~= start, "could not pause peer " .. pid)
				return nil
			end
			return function()
				if inspect(pid) == start then
					assert(signal(pid, "CONT") or inspect(pid) ~= start, "could not resume peer " .. pid)
				end
			end
		end,
	}
end

function Peers.real(policy: Policy, worktrees: string): Inventory
	local function ps(args: { string }): process.ProcessResult
		return process.run(args, { timeout = 60 })
	end
	local id = ps({ "/usr/bin/id", "-u" })
	local user = assert(Command.passed(id) and id.stdout:match("^%s*(%d+)%s*$"), "could not identify the landing user")
	local physical: string? = nil
	if fs.exists(worktrees) then
		local result = ps({ "realpath", worktrees })
		physical = assert(
			Command.passed(result) and result.stdout:match("^(/.-)%s*$"),
			"could not resolve " .. worktrees
		) .. "/"
	end
	return Peers.source(policy, worktrees, process.pid(), function()
		local result = ps({ "/bin/ps", "-U", user, "-ww", "-o", "pid=,ppid=,stat=,lstart=,command=" })
		assert(Command.passed(result), "peer census: " .. result.stderr)
		return result.stdout
	end, function(pid)
		local result = ps({ "lsof", "-a", "-p", tostring(pid), "-d", "cwd", "-Fn" })
		assert(Command.passed(result) or Command.code(result) == 1, "peer cwd: " .. result.stderr)
		return result.stdout:match("\nn([^\n]+)")
	end, function(pid)
		return Files.processState(pid)
	end, function(pid, signal)
		return Command.passed(ps({ "kill", "-" .. signal, tostring(pid) }))
	end, physical)
end

local function start<T>(run: () -> T): (number) -> { value: T }?
	local result: { value: T }? = nil
	local problem: string? = nil
	task.spawn(function()
		local ok, value = pcall(run)
		if ok then
			result = { value = value }
		else
			problem = tostring(value)
		end
	end)
	return function(seconds)
		local untilTime = os.clock() + seconds
		while result == nil and not problem and os.clock() < untilTime do
			task.wait(0.05)
		end
		assert(not problem, problem)
		return result
	end
end

export type Release = { token: string, tip: string, log: string }
export type Detached = {
	state: string,
	current: () -> Release?,
	start: ({ string }, string) -> string,
	finish: (string) -> (boolean, string?),
	record: (string) -> (),
}
export type Commands = {
	load: Load.Probe?,
	run: ({ string }, string, Source?) -> Result,
	releaseRunning: () -> boolean,
	waitForPoll: () -> (),
	detached: Detached?,
}

function Peers.withPaused<T>(source: Source, run: () -> T): T
	local resumes: { () -> () } = {}
	local errors: { string } = {}
	local function scan()
		for _, peer in source.processes() do
			local resume = source.pause(peer.pid)
			if resume then
				table.insert(resumes, resume)
			end
		end
	end
	local function check(): T
		local wait = start(run)
		while true do
			local result = wait(3)
			if result then
				return result.value
			end
			if #errors == 0 then
				local scanned, reason = pcall(scan)
				if not scanned then
					table.insert(errors, tostring(reason))
				end
			end
		end
	end
	local ok, result = pcall(function()
		local pool = source.pool
		if pool then
			return Slots.drainBeforePause(pool, scan, check)
		end
		scan()
		return check()
	end)
	if not ok then
		table.insert(errors, tostring(result))
	end
	for index = #resumes, 1, -1 do
		local resumed, reason = pcall(resumes[index])
		if not resumed then
			table.insert(errors, tostring(reason))
		end
	end
	assert(#errors == 0, table.concat(errors, "\n"))
	return result
end

Peers.SHIP_WINDOW = "EXECUTE_CHECK_WINDOW"

function Peers.shipGuard<T>(directory: string, run: () -> T, acquireSeconds: number?): T
	local function await(marker: string)
		local deadline = os.clock() + (if marker == "paused" then acquireSeconds or 300 else 300)
		while not fs.exists(directory .. "/" .. marker) do
			assert(fs.exists(directory) and os.clock() < deadline, "landing did not confirm " .. marker)
			task.wait(0.1)
		end
	end
	fs.writeStringToFile(directory .. "/request", "")
	await("paused")
	local ok, result = pcall(run)
	fs.remove(directory .. "/paused")
	await("resumed")
	fs.remove(directory .. "/resumed")
	assert(ok, tostring(result))
	return result
end

function Peers.monitorShip<T>(source: Source, log: string, run: (string) -> T): T
	local directory = log .. "." .. Files.unique()
	fs.createDirectory(directory)
	local wait = start(function()
		return run(directory)
	end)
	local ok, result = pcall(function(): T
		while true do
			local shipped = wait(0.2)
			if shipped then
				return shipped.value
			end
			if fs.exists(directory .. "/request") then
				Peers.withPaused(source, function()
					fs.move(directory .. "/request", directory .. "/paused")
					while fs.exists(directory .. "/paused") do
						if wait(0.1) then
							break
						end
					end
					return true
				end)
				fs.writeStringToFile(directory .. "/resumed", "")
			end
		end
	end)
	fs.removeDirectory(directory, { recursive = true })
	if not ok then
		pcall(wait, math.huge)
		error(result, 0)
	end
	return result
end

return Peers
