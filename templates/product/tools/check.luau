--!strict

local Command = require("@execute/tools/lib/command-result")
local Files = require("@execute/tools/lib/ops-files")
local Policy = require("@execute/tools/lib/product-lint")
local Repository = require("@verify/src/checks/repository")
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local lint = require("@verify/src/checks/lint-repository")
local parser = require("@std/syntax/parser")
local process = require("@std/process")

local binaries = require("@execute/extensions/luau/tool-binaries").project(require("@std/system").macos, fs, process)

local function installedRules(mount: string): { string }
	return Policy.installedRules(mount, fs)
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
	if fs.exists("default.project.json") then
		local runtimeRoots = Policy.rojoRuntimePaths(fs.readFileToString("default.project.json"))
		for _, problem in Policy.runtimeAliasAudit(files, fs.readFileToString, runtimeRoots) do
			table.insert(failures, problem)
		end
	end
	if fs.exists("pkg.lock.luau") then
		for _, problem in Policy.duplicates(fs.readFileToString("pkg.lock.luau")) do
			table.insert(failures, problem)
		end
	end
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
	if not Command.passed(result) then
		print(result.stderr)
		error(argv[1] .. " failed", 0)
	end
end

local function analyze(files: { string }, ...: string)
	local argv =
		{ "luau-lsp", "analyze", "--flag:LuauSolverV2=true", "--ignore=**/.lute/**", "--ignore=**/.lpm/**", ... }
	table.move(files, 1, #files, #argv + 1, argv)
	run(argv)
end

local function analyzeRuntime(runtime: { string })
	local loadLock: (string) -> Policy.DefinitionsLock = require
	local lock = loadLock("./roblox-types.lock")
	local userCache = tostring(process.homedir()) .. "/" .. lock.path
	local types, problem = Policy.definitions(lock, {
		exists = fs.exists,
		read = fs.readFileToString,
		sha256 = Files.sha256,
		fallback = function(): string?
			local common = execute({ "git", "rev-parse", "--path-format=absolute", "--git-common-dir" })
			local repo = if Command.passed(common) then common.stdout:match("^(.+)/%.git%s*$") else nil
			if repo then
				local primary = repo .. "/" .. lock.path
				if fs.exists(primary) then
					return primary
				end
			end
			return if fs.exists(userCache) then userCache else nil
		end,
		write = function(path: string, bytes: string)
			local parent = path:match("^(.+)/[^/]+$")
			if parent then
				fs.createDirectory(parent, { makeParents = true })
			end
			Files.writeFile(path, bytes)
		end,
		fetch = function(url: string, path: string): boolean
			local ok = Command.passed(execute({
				"curl",
				"--fail",
				"--location",
				"--silent",
				"--retry",
				"3",
				"--retry-delay",
				"1",
				"--create-dirs",
				"--output",
				path,
				url,
			}))
			if ok and not fs.exists(userCache) then
				local parent = userCache:match("^(.+)/[^/]+$")
				if parent then
					pcall(function()
						fs.createDirectory(parent, { makeParents = true })
					end)
				end
				pcall(function()
					Files.writeFile(userCache, fs.readFileToString(path))
				end)
			end
			return ok
		end,
	})
	assert(types, problem)
	fs.createDirectory(".lute", { makeParents = true })
	run({ binaries.rojo, "sourcemap", "default.project.json", "--output", ".lute/sourcemap.json" })
	analyze(runtime, "--platform=roblox", "--sourcemap=.lute/sourcemap.json", "--definitions=" .. types)
end

local function check()
	local mount = Policy.aliases(fs.readFileToString(".config.luau")).execute
	local tools = assert(mount, ".config.luau: bind @execute to the installed package"):gsub("^%./", "") .. "/tools/"
	run({ binaries.lute, "run", tools .. "check-comments.luau" })
	run({ binaries.lute, "run", tools .. "check-no-any.luau" })
	run({ binaries.lute, "run", tools .. "check-agentic.luau", "tools/agentic.policy" })
	run({ binaries.lute, "run", tools .. "check-bloat.luau", "tools/bloat.policy" })
	run({ binaries.lute, "run", tools .. "check-features.luau", "ACCEPTANCE.md", "FEATURES.md", "features/" })
	run({ binaries.lute, "run", tools .. "check-links.luau" })

	local files = Repository.selected({
		untracked = true,
		suffixes = { ".luau", ".lua" },
		exclude = { ["pkg.lock.luau"] = true },
	})
	local format = { "stylua", "--check", "--config-path", "stylua.toml" }
	table.move(files, 1, #files, #format + 1, format)
	run(format)
	lint(execute, fs.exists)
	checkPins(files)

	local runtime: { string }, host: { string } = {}, files
	if fs.exists("tools/roblox-types.lock.luau") then
		assert(
			fs.exists("default.project.json"),
			"tools/roblox-types.lock.luau needs default.project.json: restore the Rojo project or remove the lock"
		)
		local project = fs.readFileToString("default.project.json")
		runtime, host = Policy.runtimeFiles(files, Policy.rojoRuntimePaths(project))
	end
	analyze(host, "--platform=standard")
	if #runtime > 0 then
		analyzeRuntime(runtime)
	end
	if fs.exists("tools/place-boot.luau") then
		run({ binaries.lute, "run", "tools/place-boot.luau" })
	end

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
