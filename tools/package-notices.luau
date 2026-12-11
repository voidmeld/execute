--!strict

local fs = require("@std/fs")
local json = require("@std/json")
local Luau = require("@std/luau")
local Path = require("@std/path")
local process = require("@std/process")
local Files = require("./lib/ops-files")
local Notices = require("./lib/package-notices")

local usage =
	"usage: lute run tools/package-notices.luau <output.luau> [--check [--mirror <directory>] [<project.json> ...]]"
local output = process.args[2]
assert(output and output:match("%.luau$") and output:sub(1, 1) ~= "-", usage)
local check = process.args[3] == "--check"
local mirror: string? = nil
local firstProject = 4
if check and process.args[4] == "--mirror" then
	mirror = process.args[5]
	assert(mirror and mirror:match("^[%w_.-]+$") and mirror ~= "." and mirror ~= "..", usage)
	firstProject = 6
end
assert(check or #process.args == 2, usage)

local store = (process.env.LOOM_HOME or tostring(process.homedir()) .. "/.loom") .. "/store"
local lock = Luau.loadModule("pkg.lock.luau", {})
local expected = Notices.render({
	read = Files.readFile,
	list = function(dir: string): { string }
		local names = {}
		for _, entry in fs.listDirectory(dir) do
			if entry.type == "file" then
				table.insert(names, entry.name)
			end
		end
		return names
	end,
	manifest = function(file: string)
		return Luau.loadModule(file, {})
	end,
}, lock, store)

if check then
	assert(Files.readFile(output) == expected, output .. " is absent or stale; run the package-notices install step")
	for index = firstProject, #process.args do
		local file = process.args[index]
		assert(file:match("%.project%.json$"), usage)
		Notices.checkProject(lock, json.deserialize(fs.readFileToString(file)), file, output, mirror)
	end
elseif Files.readFile(output) ~= expected then
	local parent = Path.dirname(output)
	if not fs.exists(parent) then
		fs.createDirectory(parent, { makeParents = true })
	end
	Files.writeFile(output, expected)
end
