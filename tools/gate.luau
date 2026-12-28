--!strict

local Command = require("./lib/command-result")
local process = require("@std/process")

local fs = require("@std/fs")

local binaries = require("../extensions/luau/tool-binaries").project(require("@std/system").macos, fs, process)

local USAGE =
	"usage: lute run tools/gate.luau [--only producer]... [--tier name]... [--case id]... [--file spec]... [--name text] [--rerun] [--explain id] [--list]"
local DIRECTORY = ".lute/tmp/execute-gate"
local flags: { string } = {}
for index = 2, #process.args do
	table.insert(flags, process.args[index])
end

if #flags == 0 then
	local status = process.run({ binaries.git, "status", "--porcelain" })
	if not Command.passed(status) or string.match(status.stdout, "%S") ~= nil then
		print(
			"gate: full candidate requires a clean committed HEAD; use focused checks while editing, then commit before the full gate"
		)
		process.exit(1)
	end
end

local inspecting = table.find(flags, "--list") ~= nil or table.find(flags, "--explain") ~= nil
local installedByCaller = process.env.EXECUTE_PACKAGES_INSTALLED == "1" and fs.exists(".lpm")
if not inspecting and not installedByCaller then
	local installed = process.run({ binaries.lute, "pkg", "install", "--vendor", "--locked" })
	if not Command.passed(installed) then
		error(installed.stdout .. installed.stderr, 0)
	end
end

local Gate = require("@verify/src/gate")
local Lute = require("@verify/src/lute")
local Packages = require("./lib/packages")

local listed = process.run({ binaries.git, "ls-files", "--cached", "--others", "--exclude-standard", "--", "*.luau" })
assert(Command.passed(listed), listed.stderr)
local luauFiles: { string } = {}
for path in string.gmatch(listed.stdout, "[^\r\n]+") do
	if fs.exists(path) and path ~= "pkg.lock.luau" then
		table.insert(luauFiles, path)
	end
end
table.sort(luauFiles)

local specs = require("./test-manifest")
assert(#specs > 0, "test corpus is empty")

local analyze: { string } = {
	"luau-lsp",
	"analyze",
	"--platform=standard",
	"--flag:LuauSolverV2=true",
	"--ignore=**/.lute/**",
	"--ignore=**/.lpm/**",
}
local format: { string } = { "stylua", "--check" }
for _, path in luauFiles do
	table.insert(analyze, path)
	table.insert(format, path)
end

local function command(id: string, argv: { string }): Gate.ProducerDraft
	return { id = id, kind = "command", argv = argv, tier = "fast" }
end

local function script(id: string, path: string): Gate.ProducerDraft
	return command(id, { binaries.lute, "run", path })
end

local producers: { Gate.ProducerDraft } = {
	script("license", "tools/check-license.luau"),
	command("links", { binaries.lute, "run", "tools/check-links.luau", "--all" }),
	script("agentic", "tools/check-agentic.luau"),
	command("bloat", { binaries.lute, "run", "tools/check-bloat.luau", "tools/bloat.policy" }),
	script("type-policy", "tools/check-no-any.luau"),
	script("command-results", "tools/check-command-results.luau"),
	script("spec-style", "tools/check-spec-style.luau"),
	command("types", analyze),
	script("test-manifest", "tools/check-test-manifest.luau"),
	script("provenance", "tools/check-provenance.luau"),
	script("leakage", "tools/check-leakage.luau"),
	script("public-surface", "tools/check-public-surface.luau"),
	{
		id = "specs",
		kind = "tests",
		worker = "tools/worker.luau",
		locators = specs,
		why = "the specifications of the extension and the tools",
		deadlineSeconds = 1800,
		tier = "fast",
	},
	script("comments", "tools/check-comments.luau"),
	command("format", format),
	script("lint", "tools/run-lint.luau"),
	command("verify-check", {
		binaries.lute,
		"run",
		Packages.directory("verify") .. "/tools/verify-check.luau",
		"--ruleset",
		"generic",
		"extensions/luau",
		"tools",
	}),
	{
		id = "ecosystem-scaffold",
		kind = "command",
		argv = { binaries.lute, "run", "tools/check-ecosystem-scaffold.luau" },
		exclusive = true,
		tier = "slow",
		deadlineSeconds = 1800,
		why = "a new ecosystem project installs its recorded pins and passes its own check",
	},
	{
		id = "clean-clone",
		kind = "command",
		argv = { binaries.lute, "run", "tools/check-clean-clone.luau" },
		exclusive = true,
		tier = "slow",
		deadlineSeconds = 1800,
		why = "a fresh clone of HEAD passes the fast gate without working-tree state",
	},
}
for _, path in luauFiles do
	if string.match(path, "^examples/") ~= nil then
		table.insert(producers, script("example-" .. (string.match(path, "([^/]+)%.luau$") or path), path))
	end
end

local exitCode = Lute.gate.cli({
	id = "execute-gate",
	producers = producers,
	policy = { commandDeadlineSeconds = 900, deadlineSeconds = 3600 },
}, flags, { usage = USAGE, options = { directory = DIRECTORY } })
if exitCode ~= 0 then
	process.exit(exitCode)
end
