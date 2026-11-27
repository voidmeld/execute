--!strict
local Files = require("./ops-files")
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")

local Lock = {}

export type Identity = (number) -> string?
function Lock.owner(pid: number, identity: Identity?): string?
	local start = if identity then identity(pid) else Files.processState(pid, true)
	return if start then tostring(pid) .. "." .. start:gsub("%W", "_") else nil
end

function Lock.alive(marker: string, identity: Identity?): boolean
	local owner, pid = marker:match("^((%d+)%.[%w_]+)")
	assert(owner and pid, "invalid lock owner: " .. marker)
	return Lock.owner(assert(tonumber(pid)), identity) == owner
end

function Lock.occupied(path: string, identity: Identity?): boolean
	local listed, entries = pcall(fs.listDirectory, path)
	if not listed then
		assert(tostring(entries):find("no such file or directory", 1, true), tostring(entries))
		return false
	end
	local occupied = false
	for _, entry in entries do
		assert(entry.type == "file", "invalid lock owner in " .. path)
		if Lock.alive(entry.name, identity) then
			occupied = true
		else
			local marker = path .. "/" .. entry.name
			local removed, problem = pcall(fs.remove, marker)
			assert(removed or not fs.exists(marker), tostring(problem))
		end
	end
	return occupied
end

function Lock.tryTake(staging: string, path: string, identity: Identity?): boolean
	local taken, problem = pcall(fs.move, staging, path)
	if not taken then
		local message = tostring(problem)
		assert(message:find("directory not empty", 1, true) or message:find("file already exists", 1, true), message)
		Lock.occupied(path, identity)
	end
	return taken
end

function Lock.with<T>(path: string, lane: string, work: () -> T): T
	local directory = assert(path:match("^(.+)/[^/]+$"))
	local mkdir = process.run({ "/bin/mkdir", "-p", directory })
	assert(mkdir.ok, mkdir.stderr)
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
