--!strict

local Pins = require("../extensions/roblox/ecosystem/pins")
local Repin = require("./lib/repin")
local fs = require("@std/fs")
local process = require("@std/process")

local path = "extensions/roblox/ecosystem/pins.luau"
local write = process.args[2] == "--write"
assert(
	#process.args <= 2 and (process.args[2] == nil or write),
	"usage: lute run tools/check-ecosystem-pins.luau [--write]"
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
	if pin.follows == nil then
		local listed = process.run({ "git", "ls-remote", "--tags", "--refs", pin.source, "v*" })
		assert(listed.ok, "ecosystem-pins: could not list tags of " .. pin.source .. "\n" .. listed.stderr)
		local latest = assert(Repin.latest(listed.stdout), "ecosystem-pins: " .. pin.source .. " has no release tag")
		if latest ~= pin.rev then
			table.insert(findings, ("%s: %s pins %s and the latest release is %s"):format(path, name, pin.rev, latest))
			text = Repin.rewrite(text, { name = name, from = pin.rev, to = latest })
		end
	end
end
if #findings == 0 then
	print("ecosystem-pins: every pin is the latest release")
elseif write then
	fs.writeStringToFile(path, text)
	print(table.concat(findings, "\n"))
	print("ecosystem-pins: wrote " .. path .. "; set a followed pin to the revision its leader declares, then run")
	print("lute run tools/repin.luau verify=<the new Verify pin> and lute run tools/gate.luau")
else
	print(table.concat(findings, "\n"))
	print("Run lute run tools/check-ecosystem-pins.luau --write, then lute run tools/gate.luau")
	process.exit(1)
end
