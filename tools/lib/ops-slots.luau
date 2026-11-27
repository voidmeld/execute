--!strict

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
	assert(git.ok, git.stderr)
	local common, checkout, branch = git.stdout:gsub("\\\\", "/"):match("^([^\r\n]+)[\r\n]+([^\r\n]+)[\r\n]+([^\r\n]+)")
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

export type Reserve = (string, number?) -> string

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
	local id = owner(identity)
	local request = id .. "." .. Files.unique()
	for _, entry in fs.listDirectory(root) do
		local pending = entry.name:match("^pending%-(.+)$")
		if pending and entry.type == "dir" and not Lock.alive(pending, identity) then
			local path = root .. "/" .. entry.name
			local options: fs.RemoveDirectoryOptions = { recursive = true }
			local ok, err = pcall(fs.removeDirectory, path, options)
			assert(ok or not fs.exists(path), tostring(err))
		end
	end
	if priority then
		fs.writeStringToFile(priorities .. "/" .. request, "")
	end
	local function reserve(shard: string, onlySlot: number?): string
		assert(shard:match("^[%w_%-]+$"), "invalid worker name")
		assert(
			not onlySlot or (onlySlot >= 1 and onlySlot <= limit and onlySlot % 1 == 0),
			"slot outside configured limit"
		)
		local marker = id .. "." .. shard .. "-" .. Files.unique()
		local staging = root .. "/pending-" .. marker
		fs.createDirectory(staging)
		fs.writeStringToFile(staging .. "/" .. marker, "")
		local poll = 0.1
		while true do
			if priority or not Lock.occupied(priorities, identity) then
				for slot = onlySlot or 1, onlySlot or limit do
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
