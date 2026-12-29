--!strict
local PassRecords = require("../extensions/luau/pass-records")
local SourceScan = require("../extensions/luau/source-scan")
local Verify = require("@verify/src/core")
local WorkerSetup = require("../extensions/luau/worker-setup")
local Extensions = {}
function Extensions.ended(exitcode: number, stdout: string, stderr: string): WorkerSetup.CommandResult
	return { exitcode = exitcode, stdout = stdout, stderr = stderr }
end
function Extensions.expectRefusal(reason: string?, value: unknown, problem: string?)
	Verify.expect(value == nil):toBe(true)
	Verify.expect(problem):toBe(reason)
end
function Extensions.treeHost(tree: { [string]: { string } }): SourceScan.Host
	local function kind(path: string): string
		if tree[path] ~= nil then
			return "dir"
		end
		return if string.match(path, "%.%a+$") ~= nil then "file" else "other"
	end
	return {
		exists = function(path: string): boolean
			return kind(path) ~= "other"
		end,
		kind = kind,
		children = function(path: string): { string }
			return tree[path] or {}
		end,
	}
end
function Extensions.memoryStore(clock: { now: number }): (PassRecords.Store, { [string]: string })
	local files: { [string]: string } = {}
	local times: { [string]: number } = {}
	local store: PassRecords.Store = {
		read = function(path: string): string?
			return files[path]
		end,
		write = function(path: string, text: string)
			files[path] = text
			times[path] = clock.now
		end,
		list = function(directory: string): { PassRecords.Listed }
			local seen: { [string]: PassRecords.Listed } = {}
			for path, modified in times do
				local rest = path:sub(#directory + 2)
				if path:sub(1, #directory + 1) == directory .. "/" then
					local name = assert(rest:match("^[^/]+"))
					local entry = seen[name] or { name = name, directory = rest ~= name, modified = 0 }
					entry.modified = math.max(entry.modified, modified)
					seen[name] = entry
				end
			end
			local listed: { PassRecords.Listed } = {}
			for _, entry in seen do
				table.insert(listed, entry)
			end
			return listed
		end,
		remove = function(path: string)
			for file in table.clone(files) do
				if file == path or file:sub(1, #path + 1) == path .. "/" then
					files[file] = nil
					times[file] = nil
				end
			end
		end,
	}
	return store, files
end
return Extensions
