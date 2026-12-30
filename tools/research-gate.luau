--!strict
local Checks = require("@verify/src/checks")
local Files = require("./lib/ops-files")
local Finish = require("./lib/check-result")
local gate = require("./lib/research-gate")
local process = require("@std/process")
local usage =
	"usage: lute run <execute>/tools/research-gate.luau [--fast] [--surface=path:fragment]... [--evidence=path:label]..."
local script = process.args[1]
local rules: { [string]: { [string]: { string } } } = { surface = {}, evidence = {} }
local clone =
	{ "sh", "-c", 'lute pkg install --vendor --locked && exec "$@"', "research-gate", "lute", "run", script, "--fast" }
local fast = process.env.CI == "true"
for i = 2, #process.args do
	local arg = process.args[i]
	if arg == "--fast" then
		fast = true
	else
		local kind, path, value = arg:match("^%-%-(%a+)=([^:]+):(.+)$")
		assert(kind and rules[kind] and path and value, usage)
		local byFile = rules[kind]
		byFile[path] = byFile[path] or {}
		table.insert(byFile[path], value)
		table.insert(clone, arg)
	end
end
local errors = gate({
	tools = script:match("^(.*)/[^/]+$") or ".",
	surface = rules.surface,
	evidence = rules.evidence,
	cloneCommand = clone,
}, {
	run = function(argv)
		return process.run(argv)
	end,
	read = Files.readFile,
	exists = require("@std/fs").exists,
	cleanClone = function(config)
		return Checks.cleanClone({ command = config.command })
	end,
}, fast)
if #errors > 0 then
	table.insert(errors, "Fix the findings and rerun lute run " .. table.concat(process.args, " "))
end
Finish("research-gate", errors)
