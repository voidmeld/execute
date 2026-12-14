--!strict

local Policy = require("@execute/tools/lib/product-lint")
local Repository = require("@verify/src/checks/repository")
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local lint = require("@verify/src/checks/lint-repository")
local parser = require("@std/syntax/parser")
local process = require("@std/process")

local function installedRules(mount: string): { string }
	local paths = {}
	for _, prefix in { "/src/checks/lint-rules/", "/checks/lint-rules/" } do
		local folder = mount .. prefix
		if fs.exists(folder) then
			for _, entry in fs.listDirectory(folder) do
				if entry.type == "file" and entry.name:match("%.luau$") then
					table.insert(paths, folder .. entry.name)
				end
			end
		end
	end
	return paths
end

type Pins = { [string]: { read rev: string } }
local function checkPins(files: { string })
	local load: (string) -> { package: { dependencies: Pins?, dev_dependencies: Pins? } } = require
	local manifest = load("../pkg").package
	local pins: { [string]: string } = {}
	for _, group in { manifest.dependencies or {}, manifest.dev_dependencies or {} } do
		for name, pin in group do
			pins[name] = pin.rev
		end
	end
	local used: { [string]: boolean } = {}
	for _, path in files do
		Policy.imports(parser.parse(fs.readFileToString(path)).root, used)
	end
	local aliases = Policy.aliases(fs.readFileToString(".config.luau"))
	local registered = require("../lint.config").lute.lint.rulepaths
	local failures = Policy.audit(pins, aliases, used, registered, installedRules)
	assert(#failures == 0, table.concat(failures, "\n"))
end

local function execute(argv: { string })
	return process.run(argv)
end

local function run(argv: { string })
	local result = execute(argv)
	if result.stdout ~= "" then
		print(result.stdout)
	end
	if not result.ok then
		print(result.stderr)
		error(argv[1] .. " failed", 0)
	end
end

local function check()
	local tools = ".lpm/execute@<rev>/tools/"
	run({ "lute", "run", tools .. "check-comments.luau" })
	run({ "lute", "run", tools .. "check-no-any.luau" })
	run({ "lute", "run", tools .. "check-agentic.luau", "tools/agentic.policy" })
	run({ "lute", "run", tools .. "check-features.luau", "ACCEPTANCE.md", "FEATURES.md", "features/" })

	local files = Repository.selected({
		untracked = true,
		suffixes = { ".luau", ".lua" },
		exclude = { ["pkg.lock.luau"] = true },
	})
	local format = { "stylua", "--check", "--config-path", "stylua.toml" }
	local analyze = {
		"luau-lsp",
		"analyze",
		"--platform=standard",
		"--flag:LuauSolverV2=true",
		"--ignore=**/.lute/**",
		"--ignore=**/.lpm/**",
	}
	for _, path in files do
		table.insert(format, path)
		table.insert(analyze, path)
	end
	run(format)
	lint(execute, fs.exists)
	checkPins(files)
	run(analyze)

	for _, path in files do
		if path:match("%.verify%.luau$") then
			local suite = Verify.createHarness({ now = os.clock })
			local loadSpec: (string) -> (Verify.Harness) -> () = require
			local register = loadSpec("../" .. path:sub(1, -6))
			register(suite)
			local report = suite:run({ executor = "lute", capabilities = {}, environment = { source = path } })
			print(Verify.format(report))
			assert(report.total > 0 and report.passed == report.total, path .. " did not pass")
		end
	end
end

local ok, failure = pcall(check)
if not ok then
	error(tostring(failure) .. "\nFix the failure and rerun lute run tools/check.luau", 0)
end
print("Product checks passed")
