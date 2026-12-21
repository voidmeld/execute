--!strict

local Pins = require("../extensions/roblox/ecosystem/pins")
local Repin = require("./lib/repin")
local fs = require("@std/fs")
local process = require("@std/process")

local path = "extensions/roblox/ecosystem/pins.luau"
local mode = process.args[2]
assert(
	#process.args <= 2 and (mode == nil or mode == "--write" or mode == "--commits"),
	"usage: lute run tools/check-ecosystem-pins.luau [--write | --commits]"
)
local names: { string } = {}
for name in Pins do
	table.insert(names, name)
end
table.sort(names)
local text = fs.readFileToString(path)
local findings: { string } = {}
for _, name in names do
	local pin = Pins[name]
	local listed = process.run({ "git", "ls-remote", "--tags", pin.source, "v*" })
	assert(listed.ok, "ecosystem-pins: could not list tags of " .. pin.source .. "\n" .. listed.stderr)
	local latest = assert(Repin.latest(listed.stdout), "ecosystem-pins: " .. pin.source .. " has no release tag")
	local wanted = if pin.follows == nil and mode ~= "--commits" then latest else pin.rev
	local commit = assert(Repin.tagCommit(listed.stdout, wanted), pin.source .. " has no tag " .. wanted)
	if wanted ~= pin.rev then
		table.insert(findings, ("%s: %s pins %s and the latest release is %s"):format(path, name, pin.rev, wanted))
		text = Repin.rewrite(text, { name = name, from = pin.rev, to = wanted })
	end
	if commit ~= pin.commit then
		if wanted == pin.rev then
			table.insert(
				findings,
				("%s: %s %s now names commit %s, not the recorded %s"):format(path, name, wanted, commit, pin.commit)
			)
		end
		text = text:gsub(pin.commit, commit)
	end
end
if #findings == 0 then
	print(
		"ecosystem-pins: every pin names its recorded commit"
			.. (if mode == "--commits" then "" else " and the latest release")
	)
elseif mode == "--write" then
	fs.writeStringToFile(path, text)
	print(table.concat(findings, "\n"))
	print("ecosystem-pins: wrote " .. path .. ". Set a pin that follows another to the revision its leader declares.")
	print("Then run lute run tools/repin.luau verify=<the new Verify pin> and lute run tools/gate.luau")
else
	print(table.concat(findings, "\n"))
	print("A moved tag needs review before anything else. For a new release, run")
	print("lute run tools/check-ecosystem-pins.luau --write, then lute run tools/gate.luau")
	process.exit(1)
end
