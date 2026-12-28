--!strict
local BloatCheck = require("./lib/bloat-check")
local Command = require("./lib/command-result")
local fs = require("@std/fs")
local luau = require("@lute/luau")
local process = require("@std/process")

local path = process.args[2] or "tools/bloat.policy"
if #process.args > 2 or path:sub(1, 1) == "-" then
	error("usage: lute run <execute>/tools/check-bloat.luau [policy file]", 0)
end
local loaded, policy = pcall(function(): BloatCheck.Policy
	assert(fs.exists(path), "missing policy file")
	local value: unknown = luau.load(luau.compile(fs.readFileToString(path)), "@" .. path, {})()
	return BloatCheck.policy(value)
end)
if not loaded then
	error(`{path}: {tostring(policy)}`, 0)
end

local listed = process.run({ "git", "ls-files", "-z", "--cached", "--others", "--exclude-standard" })
assert(Command.passed(listed), listed.stderr)
local paths: { string } = {}
for file in listed.stdout:gmatch("[^%z]+") do
	if fs.exists(file) and fs.type(file) == "file" then
		table.insert(paths, file)
	end
end
local report = BloatCheck.audit(policy, paths, fs.readFileToString)
for _, tree in report.trees do
	print(`tree {tree.path} {tree.lines}/{tree.ceiling}`)
end
for _, finding in report.findings do
	print(`{finding.path}:{finding.line}: {finding.rule} {finding.detail}`)
end
if #report.findings > 0 then
	print(`Fix the findings, then rerun: lute run {process.args[1]} {path}`)
	process.exit(1)
end
print(`check-bloat: ok ({report.files} files, {report.lines} lines)`)
