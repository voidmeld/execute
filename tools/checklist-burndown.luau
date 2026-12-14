--!strict

local fs = require("@std/fs")
local process = require("@std/process")
local Checklist = require("./lib/checklist")
local Host = require("./lib/checklist-host")

local usage = "usage: checklist-burndown.luau [--id=<lua pattern>] <markdown file>... | --check <ledger>"
if process.args[2] == "--check" then
	assert(#process.args == 3, usage)
	process.exit(Host.burndown(process.args[3], "lute run " .. table.concat(process.args, " ")))
end
local idPattern = "[%u%d]+%-[%u%d]+%-%d+"
local files: { string } = {}
for index = 2, #process.args do
	local argument = process.args[index]
	local pattern = string.match(argument, "^%-%-id=(.+)$")
	if pattern then
		idPattern = pattern
	else
		table.insert(files, argument)
	end
end
assert(#files > 0, usage)
local all: { Checklist.Row } = {}
for _, path in files do
	local rows = Checklist.rows(fs.readFileToString(path), idPattern)
	print(Checklist.line(path, Checklist.tally(rows)))
	for _, row in rows do
		table.insert(all, row)
	end
end
print(Checklist.line("total", Checklist.tally(all)))
