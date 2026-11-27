--!strict
local Host = require("./ops-files")
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")

local Lock = {}

local function identity(pid: number): string?
	local start = Host.processState(pid, true)
	return if start then (start:gsub("%W", "_")) else nil
end

local function reclaim(path: string)
	local listed, entries = pcall(fs.listDirectory, path)
	if not listed then
		assert(tostring(entries):find("no such file or directory", 1, true), tostring(entries))
		return
	end
	for _, entry in entries do
		local pid, start = entry.name:match("^(%d+)%.(.+)$")
		assert(pid and start and entry.type == "file", "invalid lock owner in " .. path)
		if identity(assert(tonumber(pid))) ~= start then
			local marker = path .. "/" .. entry.name
			local removed, problem = pcall(fs.remove, marker)
			assert(removed or not fs.exists(marker), tostring(problem))
		end
	end
end

function Lock.with<T>(path: string, lane: string, work: () -> T): T
	local directory = assert(path:match("^(.+)/[^/]+$"))
	local mkdir = process.run({ "/bin/mkdir", "-p", directory })
	assert(mkdir.ok, mkdir.stderr)
	local staging = path .. "." .. Host.unique()
	local pid = process.pid()
	local owner = tostring(pid) .. "." .. assert(identity(pid), "missing lock owner PID")
	fs.createDirectory(staging)
	local held = false
	local ok, result = pcall(function()
		fs.writeStringToFile(staging .. "/" .. owner, lane .. "\n")
		local poll = 0.1
		while true do
			local taken, problem = pcall(fs.move, staging, path)
			if taken then
				held = true
				return work()
			end
			local message = tostring(problem)
			assert(
				message:find("directory not empty", 1, true) or message:find("file already exists", 1, true),
				message
			)
			reclaim(path)
			task.wait(poll)
			poll = math.min(2, poll * 2)
		end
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
