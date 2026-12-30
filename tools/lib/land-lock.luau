--!strict
local Files = require("./ops-files")
local Ops = require("./ops-util")
local fs = require("@std/fs")
local process = require("@std/process")
local system = require("@std/system")
local task = require("@std/task")
local Lock = {}
export type Identity = (number) -> string?
local own: string? = nil
function Lock.owner(pid: number, identity: Identity?): string?
	local self = not identity and pid == process.pid()
	if self and own then
		return own
	end
	local start = if identity then identity(pid) else Files.processState(pid, true)
	local marker = if start then tostring(pid) .. "." .. start:gsub("%W", "_") else nil
	if self then
		own = marker
	end
	return marker
end
function Lock.alive(marker: string, identity: Identity?): boolean
	local owner, pid = marker:match("^((%d+)%.[%w_]+)")
	assert(owner and pid, "invalid lock owner: " .. marker)
	return Lock.owner(assert(tonumber(pid)), identity) == owner
end
function Lock.entries(path: string): { fs.DirectoryEntry }
	local listed, entries = pcall(fs.listDirectory, path)
	if not listed then
		assert(tostring(entries):find("no such file or directory", 1, true), tostring(entries))
		return {}
	end
	return entries
end
function Lock.occupied(path: string, identity: Identity?): boolean
	local occupied = false
	for _, entry in Lock.entries(path) do
		assert(entry.type == "file", "invalid lock owner in " .. path)
		if Lock.alive(entry.name, identity) then
			occupied = true
		else
			Ops.removeFile(path .. "/" .. entry.name)
		end
	end
	return occupied
end
function Lock.tryTake(staging: string, path: string, identity: Identity?): boolean
	if system.win32 and fs.exists(path) then
		if not Lock.occupied(path, identity) then
			local removed, err = pcall(fs.removeDirectory, path, nil)
			local message = tostring(err)
			assert(
				removed or message:find("no such file", 1, true) or message:find("directory not empty", 1, true),
				message
			)
		end
		return false
	end
	local taken, problem = pcall(fs.move, staging, path)
	if not taken then
		local message = tostring(problem)
		assert(
			message:find("directory not empty", 1, true)
				or message:find("file already exists", 1, true)
				or (system.win32 and fs.exists(path)),
			message
		)
		Lock.occupied(path, identity)
	end
	return taken
end
function Lock.with<T>(path: string, lane: string, work: () -> T): T
	local directory = assert(path:match("^(.+)/[^/]+$"))
	if not fs.exists(directory) then
		local options: fs.CreateDirectoryOptions = { makeParents = true }
		local made, problem = pcall(fs.createDirectory, directory, options)
		assert(made or fs.exists(directory), tostring(problem))
	end
	local staging = path .. "." .. Files.unique()
	local owner = assert(Lock.owner(process.pid()), "missing lock owner PID")
	fs.createDirectory(staging)
	local held = false
	local ok, result = pcall(function()
		fs.writeStringToFile(staging .. "/" .. owner, lane .. "\n")
		local poll = 0.1
		while not Lock.tryTake(staging, path) do
			task.wait(poll)
			poll = math.min(2, poll * 2)
		end
		held = true
		return work()
	end)
	if held then
		fs.move(path, staging)
	end
	fs.removeDirectory(staging, { recursive = true })
	if not ok then
		error(result, 0)
	end
	return result
end
return Lock
