--!strict

local Repin = require("./lib/repin")
local fs = require("@std/fs")
local process = require("@std/process")

local usage = "usage: lute run <execute>/tools/repin.luau [--latest] [<name>=<release tag or full commit>]..."
local requested: { [string]: string } = {}
local latest = false
for index = 2, #process.args do
	local argument = process.args[index]
	local name, rev = argument:match("^([%w_%-]+)=(.+)$")
	if argument == "--latest" then
		latest = true
	elseif name and rev then
		requested[name] = rev
	else
		error(usage, 0)
	end
end
assert(fs.exists("pkg.luau"), "repin: run from the root that holds pkg.luau")
local manifest = fs.readFileToString("pkg.luau")
local pins = Repin.pins(manifest)
if latest then
	for name, pin in pins do
		if requested[name] == nil and pin.source:match("^https://") then
			local listed = process.run({ "git", "ls-remote", "--tags", "--refs", pin.source, "v*" })
			assert(listed.ok, "repin: could not list tags of " .. pin.source .. "\n" .. listed.stderr)
			requested[name] = Repin.latest(listed.stdout) or pin.rev
		end
	end
end
assert(next(requested) ~= nil, usage)
local changes, problem = Repin.plan(manifest, requested)
if not changes then
	error("repin: " .. tostring(problem), 0)
end
if #changes == 0 then
	print("repin: every named pin is already current")
	return
end
local listed = process.run({ "git", "ls-files", "--cached", "--others", "--exclude-standard" })
assert(listed.ok, "repin: run inside a Git checkout\n" .. listed.stderr)
local suffixes = { "%.luau$", "%.lua$", "%.md$", "%.json$", "%.toml$", "%.ya?ml$", "%.policy$" }
for path in listed.stdout:gmatch("[^\r\n]+") do
	local text = false
	for _, suffix in suffixes do
		text = text or path:match(suffix) ~= nil
	end
	if text and path ~= "pkg.lock.luau" and fs.exists(path) then
		local before = fs.readFileToString(path)
		local after, total = before, 0
		for _, change in changes do
			local count
			after, count = Repin.rewrite(after, change, pins[change.name].source)
			total += count
		end
		if total > 0 then
			fs.writeStringToFile(path, after)
			print(("repinned %s (%d)"):format(path, total))
		end
	end
end
for _, change in changes do
	print(("%s %s -> %s"):format(change.name, change.from, change.to))
end
print("Next: lute pkg install --vendor, then the package-skills step and the project's check.")
