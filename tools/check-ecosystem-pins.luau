--!strict

local Command = require("./lib/command-result")
local Pins = require("../extensions/roblox/ecosystem/pins")
local Repin = require("./lib/repin")
local fs = require("@std/fs")
local process = require("@std/process")

local USAGE = "usage: lute run tools/check-ecosystem-pins.luau [--commits] [--write [--accept-moved]]"
local path = "extensions/roblox/ecosystem/pins.luau"
local commitsOnly, write, acceptMoved = false, false, false
for index = 2, #process.args do
	local flag = process.args[index]
	if flag == "--commits" then
		commitsOnly = true
	elseif flag == "--write" then
		write = true
	elseif flag == "--accept-moved" then
		acceptMoved = true
	else
		error(USAGE, 0)
	end
end
assert(not acceptMoved or write, USAGE)

local names: { string } = {}
for name in Pins do
	table.insert(names, name)
end
table.sort(names)
local text = fs.readFileToString(path)
local behind: { string }, moved: { string } = {}, {}
for _, name in names do
	local pin = Pins[name]
	local listed = process.run({ "git", "ls-remote", "--tags", pin.source, "v*" })
	assert(Command.passed(listed), "ecosystem-pins: could not list tags of " .. pin.source .. "\n" .. listed.stderr)
	local audit, problem = Repin.audit(pin, listed.stdout, not commitsOnly)
	if not audit then
		error("ecosystem-pins: " .. tostring(problem), 0)
	end
	if audit.moved then
		table.insert(
			moved,
			("%s: %s %s no longer names the recorded commit %s"):format(path, name, pin.rev, pin.commit)
		)
	end
	if audit.behind then
		table.insert(behind, ("%s: %s pins %s and the latest release is %s"):format(path, name, pin.rev, audit.rev))
		text = Repin.rewrite(text, { name = name, from = pin.rev, to = audit.rev, commit = audit.commit })
	end
	text = text:gsub(pin.commit, audit.commit)
end
for _, finding in moved do
	print(finding)
end
for _, finding in behind do
	print(finding)
end
if #moved > 0 and not (write and acceptMoved) then
	print("A release tag moved. Review the upstream history before anything else.")
	print("To record the new commit, run lute run tools/check-ecosystem-pins.luau --write --accept-moved")
	process.exit(1)
elseif #moved + #behind == 0 then
	print(
		"ecosystem-pins: every pin names its recorded commit" .. (if commitsOnly then "" else " and the latest release")
	)
elseif write then
	fs.writeStringToFile(path, text)
	print("ecosystem-pins: wrote " .. path .. ". Set a pin that follows another to the revision its leader declares.")
	print("Then run lute run tools/repin.luau verify=<the new Verify pin> and lute run tools/gate.luau")
else
	print("Run lute run tools/check-ecosystem-pins.luau --write, then lute run tools/gate.luau")
	process.exit(1)
end
