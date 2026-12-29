--!strict

local Command = require("./command-result")
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")
local Lock = require("./land-lock")

local Files = require("./ops-files")
local Slots = {}

function Slots.limit(value: string?, default: number): number
	local limit = if value then tonumber(value) else default
	assert(limit and limit >= 1 and limit < math.huge and limit % 1 == 0, "expected a positive check slot count")
	return limit
end

function Slots.priority(trunk: string, releaseTrees: string, requested: boolean): boolean
	if requested then
		return true
	end
	local git = process.run({
		"git",
		"rev-parse",
		"--path-format=absolute",
		"--git-common-dir",
		"--show-toplevel",
		"--abbrev-ref",
		"HEAD",
	})
	assert(Command.passed(git), git.stderr)
	local common, checkout, branch = git.stdout:gsub("\\", "/"):match("^([^\r\n]+)[\r\n]+([^\r\n]+)[\r\n]+([^\r\n]+)")
	assert(common and checkout and branch, "cannot identify check checkout")
	if common == checkout .. "/.git" then
		return branch == trunk
	end
	local primary = common:match("^(.+)/%.git$")
	local prefix = if primary then primary .. "/" .. releaseTrees .. "/" else nil
	return prefix ~= nil and checkout:sub(1, #prefix) == prefix
end

local function owner(identity: Lock.Identity?): string
	return assert(Lock.owner(process.pid(), identity), "missing process identity")
end

local function mkdir(path: string)
	local opts: fs.CreateDirectoryOptions = { makeParents = true }
	while not fs.exists(path) do
		local ok, err = pcall(fs.createDirectory, path, opts)
		assert(ok or tostring(err):find("file already exists", 1, true) ~= nil, tostring(err))
	end
	assert(fs.type(path) == "dir", "not a directory: " .. path)
end

export type Reserve = (string, number?, number?) -> string

type Span = { first: number, last: number }

local function enqueue(queue: string, id: string, priority: boolean, identity: Lock.Identity?, span: Span?): string
	local staging = queue .. "/pending-" .. id .. "-" .. Files.unique()
	fs.createDirectory(staging)
	local range = if span then ("." .. span.first .. "-" .. span.last) else ""
	fs.writeStringToFile(staging .. "/" .. id .. (if priority then ".p" else ".o") .. range, "")
	local number = 0
	for _, entry in Lock.entries(queue) do
		number = math.max(number, tonumber(entry.name) or 0)
	end
	while true do
		number += 1
		local name = ("%012d"):format(number)
		if Lock.tryTake(staging, queue .. "/" .. name, identity) then
			return name
		end
	end
end

local function waiter(name: string): (string, Span)
	local class, first, last = name:match("%.([po])%.(%d+)%-(%d+)$")
	if class and first and last then
		return class, { first = assert(tonumber(first)), last = assert(tonumber(last)) }
	end
	return name:match("%.([po])$") or "o", { first = 1, last = math.huge }
end

local function waitingAhead(queue: string, place: string, priority: boolean, identity: Lock.Identity?): { Span }
	local ahead: { Span } = {}
	for _, entry in Lock.entries(queue) do
		if entry.type == "dir" and tonumber(entry.name) and entry.name < place then
			local path = queue .. "/" .. entry.name
			local live = false
			for _, owner in Lock.entries(path) do
				if Lock.alive(owner.name, identity) then
					live = true
					local class, span = waiter(owner.name)
					if not priority or class == "p" then
						table.insert(ahead, span)
					end
				else
					local marker = path .. "/" .. owner.name
					local removed, problem = pcall(fs.remove, marker)
					assert(removed or not fs.exists(marker), tostring(problem))
				end
			end
			if not live then
				pcall(fs.removeDirectory, path, nil)
			end
		end
	end
	return ahead
end

local function claimed(ahead: { Span }, slot: number): boolean
	for _, span in ahead do
		if slot >= span.first and slot <= span.last then
			return true
		end
	end
	return false
end

local function rmdir(path: string)
	local opts: fs.RemoveDirectoryOptions = { recursive = true }
	local ok, err = pcall(fs.removeDirectory, path, opts)
	assert(ok or not fs.exists(path), tostring(err))
end

local function guarded<T>(work: () -> T, cleanup: () -> ()): T
	local ok, value = pcall(work)
	cleanup()
	if not ok then
		error(value, 0)
	end
	return value
end

type Acquire = (string, number?, number?, boolean?) -> string
type Id = Lock.Identity
type Wait = (number) -> ()
type Fn<T> = () -> T

local function runSession<T>(root: string, priority: boolean, limit: number, work: (Acquire) -> T, id: Id?, wait: Wait?): T
	assert(limit >= 1 and limit % 1 == 0 and limit < math.huge, "expected a positive slot limit")
	local priorities, queue = root .. "/priority", root .. "/queue"
	mkdir(priorities)
	mkdir(queue)
	local me = owner(id)
	local request = me .. "." .. Files.unique()
	for _, directory in { root, queue } do
		for _, entry in fs.listDirectory(directory) do
			local pending = entry.name:match("^pending%-(.+)$")
			if pending and entry.type == "dir" and not Lock.alive(pending, id) then
				rmdir(directory .. "/" .. entry.name)
			end
		end
	end
	if priority then
		fs.writeStringToFile(priorities .. "/" .. request, "")
	end
	local function acquire(shard: string, firstSlot: number?, lastSlot: number?, honorPriority: boolean?): string
		assert(shard:match("^[%w_%-]+$"), "invalid worker name")
		local first, last = firstSlot or 1, lastSlot or firstSlot or limit
		assert(first >= 1 and last <= limit and first % 1 == 0 and last % 1 == 0, "slot outside configured limit")
		assert(first <= last, "empty slot range")
		local enforce = honorPriority ~= false
		local marker = me .. "." .. shard .. "-" .. Files.unique()
		local staging = root .. "/pending-" .. marker
		fs.createDirectory(staging)
		fs.writeStringToFile(staging .. "/" .. marker, "")
		local span: Span? = if first == 1 and last == limit then nil else { first = first, last = last }
		local place = if firstSlot and not lastSlot then nil else enqueue(queue, me, priority, id, span)
		local function take(): string
			local poll = 0.1
			while true do
				local ticket = place
				local ahead = if ticket then waitingAhead(queue, ticket, priority, id) else {}
				if priority or not enforce or not Lock.occupied(priorities, id) then
					for slot = first, last do
						if claimed(ahead, slot) then
							continue
						end
						local name = "slot-" .. slot
						local path = root .. "/" .. name
						if Lock.tryTake(staging, path, id) then
							if priority or not enforce or not Lock.occupied(priorities, id) then
								return name .. "/" .. marker
							end
							fs.createDirectory(staging)
							fs.move(path .. "/" .. marker, staging .. "/" .. marker)
							break
						end
					end
				end
				local pause = wait
				if pause then
					pause(poll)
				else
					task.wait(poll)
				end
				poll = math.min(2, poll * 2)
			end
		end
		local taken, ticket = pcall(take)
		if place then
			rmdir(queue .. "/" .. place)
		end
		if not taken then
			pcall(rmdir, staging)
			error(ticket, 0)
		end
		return ticket
	end
	return guarded(function(): T
		return work(acquire)
	end, function()
		if priority then
			fs.remove(priorities .. "/" .. request)
		end
	end)
end

local function holdAll<T>(root: string, count: number, name: string, acquire: Acquire, work: Fn<T>): T
	local held: { string } = {}
	return guarded(function(): T
		for slot = 1, count do
			table.insert(held, acquire(name, slot, nil, slot == 1))
		end
		return work()
	end, function()
		for index = #held, 1, -1 do
			Slots.release(root, held[index])
		end
	end)
end

function Slots.withRun<T>(root: string, priority: boolean, limit: number, work: (Reserve) -> T, id: Id?, wait: Wait?): T
	return runSession(root, priority, limit, function(acquire)
		return work(function(shard, first, last)
			return acquire(shard, first, last, true)
		end)
	end, id, wait)
end

function Slots.withChannel<T>(r: string, ch: string, n: number, p: boolean, f: Fn<T>, s: string?, id: Id?, w: Wait?): T
	assert(ch:match("^[%w_%-]+$"), "invalid channel name")
	local channelRoot = r .. "/" .. ch
	return Slots.withRun(channelRoot, p, n, function(reserve)
		local ticket = reserve(s or ch)
		return guarded(f, function()
			Slots.release(channelRoot, ticket)
		end)
	end, id, w)
end

function Slots.withAll<T>(r: string, n: number, p: boolean, f: Fn<T>, s: string?, id: Id?, w: Wait?): T
	return runSession(r, p, n, function(acquire)
		return holdAll(r, n, s or "all", acquire, f)
	end, id, w)
end

local function reservation(root: string, ticket: string): (string, string)
	local slot, marker = ticket:match("^(slot%-%d+)/(%d+%.[%w_]+%.[%w_%-]+)$")
	assert(slot and marker, "invalid slot reservation")
	return root .. "/" .. slot, marker
end

function Slots.adopt(root: string, ticket: string, identity: Lock.Identity?)
	local path, marker = reservation(root, ticket)
	fs.move(path .. "/" .. marker, path .. "/" .. owner(identity) .. "." .. marker)
end

function Slots.release(root: string, ticket: string)
	local path, marker = reservation(root, ticket)
	local listed, entries = pcall(fs.listDirectory, path)
	if not listed then
		assert(tostring(entries):find("no such file or directory", 1, true), tostring(entries))
		return
	end
	for _, entry in entries do
		if entry.name == marker or entry.name:sub(-#marker - 1) == "." .. marker then
			local file = path .. "/" .. entry.name
			local ok, err = pcall(fs.remove, file)
			assert(ok or not fs.exists(file), tostring(err))
		end
	end
end

export type Pool = { directory: string, limit: number, identity: Lock.Identity? }
function Slots.drainBeforePause<T>(pool: Pool, pause: () -> (), work: () -> T): T
	return runSession(pool.directory, true, pool.limit, function(acquire)
		holdAll(pool.directory, pool.limit, "pause", acquire, function()
			pause()
			return true
		end)
		return work()
	end, pool.identity)
end
return Slots
