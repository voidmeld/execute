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
	local ok, err = pcall(fs.createDirectory, path, nil)
	assert(ok or fs.type(path) == "dir", tostring(err))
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

local function leave(queue: string, place: string)
	local path = queue .. "/" .. place
	local options: fs.RemoveDirectoryOptions = { recursive = true }
	local ok, err = pcall(fs.removeDirectory, path, options)
	assert(ok or not fs.exists(path), tostring(err))
end

function Slots.withRun<T>(
	root: string,
	priority: boolean,
	limit: number,
	work: (Reserve) -> T,
	identity: Lock.Identity?,
	waitForSlot: ((number) -> ())?
): T
	assert(limit >= 1 and limit % 1 == 0 and limit < math.huge, "expected a positive slot limit")
	mkdir(root)
	local priorities = root .. "/priority"
	mkdir(priorities)
	local queue = root .. "/queue"
	mkdir(queue)
	local id = owner(identity)
	local request = id .. "." .. Files.unique()
	for _, directory in { root, queue } do
		for _, entry in fs.listDirectory(directory) do
			local pending = entry.name:match("^pending%-(.+)$")
			if pending and entry.type == "dir" and not Lock.alive(pending, identity) then
				local path = directory .. "/" .. entry.name
				local options: fs.RemoveDirectoryOptions = { recursive = true }
				local ok, err = pcall(fs.removeDirectory, path, options)
				assert(ok or not fs.exists(path), tostring(err))
			end
		end
	end
	if priority then
		fs.writeStringToFile(priorities .. "/" .. request, "")
	end
	local function inside(slot: number?): boolean
		return not slot or (slot >= 1 and slot <= limit and slot % 1 == 0)
	end
	local function reserve(shard: string, firstSlot: number?, lastSlot: number?): string
		assert(shard:match("^[%w_%-]+$"), "invalid worker name")
		assert(inside(firstSlot) and inside(lastSlot), "slot outside configured limit")
		local first = firstSlot or 1
		local last = lastSlot or firstSlot or limit
		assert(first <= last, "empty slot range")
		local marker = id .. "." .. shard .. "-" .. Files.unique()
		local staging = root .. "/pending-" .. marker
		fs.createDirectory(staging)
		fs.writeStringToFile(staging .. "/" .. marker, "")
		local span: Span? = if first == 1 and last == limit then nil else { first = first, last = last }
		local place = if firstSlot and not lastSlot then nil else enqueue(queue, id, priority, identity, span)
		local function take(): string
			local poll = 0.1
			while true do
				local ticket = place
				local ahead = if ticket then waitingAhead(queue, ticket, priority, identity) else {}
				if priority or not Lock.occupied(priorities, identity) then
					for slot = first, last do
						if claimed(ahead, slot) then
							continue
						end
						local name = "slot-" .. slot
						local path = root .. "/" .. name
						if Lock.tryTake(staging, path, identity) then
							if priority or not Lock.occupied(priorities, identity) then
								return name .. "/" .. marker
							end
							fs.createDirectory(staging)
							fs.move(path .. "/" .. marker, staging .. "/" .. marker)
							break
						end
					end
				end
				local wait = waitForSlot
				if wait then
					wait(poll)
				else
					task.wait(poll)
				end
				poll = math.min(2, poll * 2)
			end
		end
		local taken, ticket = pcall(take)
		if place then
			leave(queue, place)
		end
		if not taken then
			error(ticket, 0)
		end
		return ticket
	end
	local ok, result = pcall(work, reserve)
	if priority then
		fs.remove(priorities .. "/" .. request)
	end
	if not ok then
		error(result, 0)
	end
	return result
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
	return Slots.withRun(pool.directory, true, pool.limit, function(reserve)
		local held: { string } = {}
		local ok, err = pcall(function()
			for slot = 1, pool.limit do
				table.insert(held, reserve("pause", slot))
			end
			pause()
		end)
		for _, ticket in held do
			Slots.release(pool.directory, ticket)
		end
		assert(ok, tostring(err))
		return work()
	end, pool.identity)
end
return Slots
