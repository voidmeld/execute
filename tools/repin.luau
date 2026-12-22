--!strict

local Command = require("./lib/command-result")
local Repin = require("./lib/repin")
local fs = require("@std/fs")
local process = require("@std/process")

local usage =
	"usage: lute run <execute>/tools/repin.luau [--latest] [--exclude=<path>]... [<name>=<release tag or full commit>]..."
local explicit: { [string]: string } = {}
local excluded: { [string]: boolean } = { ["pkg.lock.luau"] = true, ["CHANGELOG.md"] = true }
local latest = false
for index = 2, #process.args do
	local argument = process.args[index]
	local name, rev = argument:match("^([%w_%-]+)=(.+)$")
	local skip = argument:match("^%-%-exclude=(.+)$")
	if argument == "--latest" then
		latest = true
	elseif skip then
		excluded[skip] = true
	elseif name and rev then
		explicit[name] = rev
	else
		error(usage, 0)
	end
end
assert(fs.exists("pkg.luau"), "repin: run from the root that holds pkg.luau")
local manifest = fs.readFileToString("pkg.luau")
local pins = Repin.pins(manifest)

local scratch = ".lute/tmp/repin-" .. tostring(process.pid())
local commits: { [string]: string } = {}
local function fetch(source: string, ref: string): string?
	fs.createDirectory(scratch, { makeParents = true })
	local function git(...: string): process.ProcessResult
		return process.run({ "git", ... }, { cwd = scratch })
	end
	local found: string? = nil
	if Command.passed(git("init", "-q", "--bare")) and Command.passed(git("fetch", "-q", "--depth=1", source, ref)) then
		local shown = git("show", "FETCH_HEAD:pkg.luau")
		found = if Command.passed(shown) then shown.stdout else ""
		local named = git("rev-parse", "--verify", "FETCH_HEAD^{commit}")
		commits[source .. " " .. ref] = if Command.passed(named) then named.stdout:match("^%x+") else nil
	end
	fs.removeDirectory(scratch, { recursive = true })
	return found
end

local requested = explicit
if latest then
	local listings: { [string]: string } = {}
	for name, pin in pins do
		if explicit[name] == nil and pin.source:match("^https://") then
			local listed = process.run({ "git", "ls-remote", "--tags", "--refs", pin.source, "v*" })
			assert(Command.passed(listed), "repin: could not list tags of " .. pin.source .. "\n" .. listed.stderr)
			listings[name] = listed.stdout
		end
	end
	requested = Repin.latestFor(pins, listings, explicit)
end
assert(next(requested) ~= nil, usage)
for name in requested do
	if not pins[name] then
		error("repin: pkg.luau pins no " .. name .. ": add the dependency first", 0)
	end
end
local declared: { [string]: Repin.Pins } = {}
for name, pin in pins do
	local target = requested[name] or pin.rev
	if pin.source:match("^https://") then
		local remote, problem = Repin.exists(pin.source, target, fetch)
		if remote then
			declared[name] = Repin.declares(remote)
		elseif requested[name] then
			error("repin: " .. tostring(problem), 0)
		else
			print(("repin: warning: could not read %s %s, so nothing follows it this run"):format(name, target))
		end
	end
end
local resolved, conflict = Repin.follow(pins, requested, explicit, declared)
if not resolved then
	error("repin: " .. tostring(conflict), 0)
end
local changes, problem = Repin.plan(manifest, resolved)
if not changes then
	error("repin: " .. tostring(problem), 0)
end
if #changes == 0 then
	print("repin: every named pin is already current")
	return
end
local moves: { Repin.Change } = {}
for _, change in changes do
	local source, ref = pins[change.name].source, "refs/tags/" .. change.to
	if change.to:match("^v") and not commits[source .. " " .. ref] then
		fetch(source, ref)
	end
	table.insert(moves, {
		name = change.name,
		from = change.from,
		to = change.to,
		commit = commits[source .. " " .. ref],
	})
end
local listed = process.run({ "git", "ls-files", "--cached", "--others", "--exclude-standard" })
assert(Command.passed(listed), "repin: run inside a Git checkout\n" .. listed.stderr)
local written: { { path: string, text: string, total: number } } = {}
local suffixes = { "%.luau$", "%.lua$", "%.md$", "%.json$", "%.toml$", "%.ya?ml$", "%.policy$" }
for path in listed.stdout:gmatch("[^\r\n]+") do
	local text = false
	for _, suffix in suffixes do
		text = text or path:match(suffix) ~= nil
	end
	if text and not excluded[path] and fs.exists(path) then
		local before = fs.readFileToString(path)
		local after, total = before, 0
		for _, change in moves do
			local ok, result, count = pcall(Repin.rewrite, after, change, pins[change.name].source)
			if not ok then
				error(("repin: %s: %s. Nothing was written."):format(path, tostring(result)), 0)
			end
			after, total = result, total + count
		end
		if total > 0 then
			table.insert(written, { path = path, text = after, total = total })
		end
	end
end
for _, file in written do
	fs.writeStringToFile(file.path, file.text)
	print(("repinned %s (%d)"):format(file.path, file.total))
end
for _, change in changes do
	print(("%s %s -> %s"):format(change.name, change.from, change.to))
end
print("Next: lute pkg install --vendor, then the package-skills step and the project's check.")
