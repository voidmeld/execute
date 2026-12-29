--!strict
local Command = require("./lib/command-result")
local Temporary = require("@verify/src/checks").temporaryDirectory
local fs = require("@std/fs")
local process = require("@std/process")
local REV = string.rep("a", 40)
local lute = tostring(process.execPath())
local token = process.env.EXECUTE_INSTALL_TOKEN or ""
if token == "" then
	token = process.env.GITHUB_TOKEN or ""
end
local withheld = { EXECUTE_INSTALL_TOKEN = "", GITHUB_TOKEN = "", GH_TOKEN = "" }
local function sh(cwd: string, ...: string): process.ProcessResult
	return process.run({ ... }, { cwd = cwd, env = withheld })
end
local function expectPassed(result: process.ProcessResult, command: string, cwd: string)
	assert(Command.passed(result), command .. " failed in " .. cwd .. "\n" .. result.stdout .. result.stderr)
end
local function must(cwd: string, ...: string): string
	local result = sh(cwd, ...)
	expectPassed(result, table.concat({ ... }, " "), cwd)
	return result.stdout
end
local function install(cwd: string)
	local env = table.clone(withheld)
	env.GITHUB_TOKEN = token
	local result = process.run({ lute, "pkg", "install", "--vendor" }, { cwd = cwd, env = env })
	expectPassed(result, "lute pkg install --vendor", cwd)
end
local function rejects(project: string, path: string, anchor: string, addition: string, message: string)
	local full = project .. "/" .. path
	local original = fs.readFileToString(full)
	local start, finish = original:find(anchor, 1, true)
	assert(start and finish, path .. " no longer holds " .. anchor)
	fs.writeStringToFile(full, original:sub(1, finish) .. addition .. original:sub(finish + 1))
	local result = sh(project, lute, "run", "tools/check.luau")
	fs.writeStringToFile(full, original)
	local output = result.stdout .. result.stderr
	assert(
		not Command.passed(result) and output:find(message, 1, true),
		"the scaffolded check accepted a broken " .. path .. "; expected " .. message .. "\n" .. output
	)
end

must(".", lute, "run", "tools/check-ecosystem-pins.luau", "--commits")
Temporary.run(Temporary.root(), "ecosystem-scaffold", function(home)
	local package, project = home .. "/execute", home .. "/project"
	for path in must(".", lute, "pkg", "publish", "--list"):gmatch("[^\r\n]+") do
		if path ~= "PUBLISHED_README.md" then
			local full = package .. "/" .. path
			fs.createDirectory(assert(full:match("^(.*)/")), { makeParents = true })
			fs.copy(path, full)
		end
	end
	must(
		".",
		lute,
		"run",
		package .. "/tools/scaffold-product.luau",
		project,
		"--execute=" .. REV,
		"--roblox-ecosystem"
	)
	must(project, "git", "init", "-q", "-b", "main")
	must(project, "rokit", "install", "--no-trust-check")
	local manifest = fs.readFileToString(project .. "/pkg.luau")
	local pinned = ('sourceKind = "github",\n\t\t\t\tsource = "https://github.com/voidmeld/execute",\n\t\t\t\trev = "%s",'):format(
		REV
	)
	local start, finish = manifest:find(pinned, 1, true)
	assert(start and finish, "the scaffolded pkg.luau does not pin execute at the requested revision")
	local localSource = ('sourceKind = "path",\n\t\t\t\tsource = "%s",'):format(package)
	fs.writeStringToFile(project .. "/pkg.luau", manifest:sub(1, start - 1) .. localSource .. manifest:sub(finish + 1))
	install(project)
	fs.writeStringToFile(project .. "/pkg.luau", manifest)
	must(project, "cp", "-R", package, project .. "/.lpm/execute@" .. REV)
	local lock = fs.readFileToString(project .. "/pkg.lock.luau")
	local _, composes = lock:gsub('%["compose@[^"]+"%]%s*=', "")
	assert(
		composes == 1,
		"the pins resolve " .. composes .. " Compose packages; set compose to the revision Facet declares"
	)
	must(project, lute, "run", ".lpm/execute@" .. REV .. "/tools/package-skills.luau")
	must(project, "git", "add", "-A")
	local passed = must(project, lute, "run", "tools/check.luau")
	for _, line in { "check-bloat: ok", "place boot: built", "Product checks passed", "src/shared/Starter.verify.luau" } do
		assert(passed:find(line, 1, true), "the scaffolded check did not print " .. line .. "\n" .. passed)
	end
	local server, typed = "src/server/main.server.luau", "\n\tlocal typed: number = game.Name\n\tprint(typed)"
	local used, budget = passed:match("cold%-context (%d+)/(%d+) bytes")
	local headroom = (tonumber(budget) or 0) - (tonumber(used) or 0)
	assert(
		budget == "4096" and headroom >= 400,
		"the scaffold leaves " .. headroom .. " bytes of the 4096-byte cold budget at a full commit pin; keep 400"
	)
	rejects(project, server, "admission.forget(keyFor(player))", typed, "TypeError")
	rejects(
		project,
		"src/client/main.client.luau",
		"app.mount(Home)",
		'\nif Starter.REMOTE ~= "" then\n\terror("unbootable")\nend',
		"unbootable"
	)
	local alias = '\nStarter.play = require("@play/src/core/persistence")'
	rejects(project, "src/shared/Starter.luau", "local Starter = {}", alias, "Lute-only require '@play'")
	local silent = "\n\treply = nil"
	rejects(project, server, "local reply = Starter.reply(arguments[1])", silent, "round trip did not complete")
	return true
end)
print("ecosystem-scaffold: a new ecosystem project installs, passes its check and rejects four broken edits")
