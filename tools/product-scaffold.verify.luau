--!strict

local Bdd = require("@verify/src/bdd")
local Packages = require("./lib/packages")
local Scaffold = require("./lib/product-scaffold")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local process = require("@std/process")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	test.it("pins the package, alias and shared guides while linking local documents", function()
		local files: { [string]: string } = {}
		for _, file in Scaffold.plan("v9.9.9", fs.readFileToString) do
			expect(files[file.path]):toBe(nil)
			files[file.path] = file.text
		end
		local policy = files["tools/agentic.policy"]
		for _, name in { "STATE", "STRATEGY", "OPERATOR", "FEATURES", "OWNER", "BACKLOG", "ACCEPTANCE" } do
			expect(files[name .. ".md"] ~= nil):toBe(true)
			expect(policy:find("\ndoc " .. name .. ".md\n", 1, true) ~= nil):toBe(true)
			expect(policy:find("\ntarget " .. name .. ".md\n", 1, true) ~= nil):toBe(true)
		end
		expect(policy:find("\nroot AGENTS.md\n", 1, true) ~= nil):toBe(true)
		expect(policy:match("^budget %d+\n") ~= nil):toBe(true)
		expect(files["AGENTS.md"]:find("\n## Where things are\n", 1, true) ~= nil):toBe(true)
		local check = files["tools/check.luau"]
		expect(check:find('tools = ".lpm/execute@v9.9.9/tools/"', 1, true) ~= nil):toBe(true)
		expect(check:find('tools .. "check-agentic.luau", "tools/agentic.policy" }', 1, true) ~= nil):toBe(true)
		expect(files["AGENTS.md"]:find("lute run tools/seat.luau", 1, true) ~= nil):toBe(true)
		expect(files["AGENTS.md"]:find("lute run tools/check.luau", 1, true) ~= nil):toBe(true)
		local verify = Packages.directory("verify")
		expect(files[".config.luau"]:find(verify, 1, true) ~= nil):toBe(true)
		for _, setting in { 'languageMode = "strict"', "typeErrors = true", "lintErrors = true" } do
			expect(files[".config.luau"]:find(setting, 1, true) ~= nil):toBe(true)
		end
		local settings = {
			'indent_type = "Tabs"',
			"column_width = 120",
			'quote_style = "AutoPreferDouble"',
			'call_parentheses = "Input"',
			'collapse_simple_statement = "Never"',
			"[sort_requires]\nenabled = true",
		}
		for _, setting in settings do
			expect(files["stylua.toml"]:find(setting, 1, true) ~= nil):toBe(true)
		end
		local rules = verify .. "/src/checks/lint-rules/"
		for _, entry in fs.listDirectory(rules) do
			if entry.name:match("%.luau$") then
				expect(files["lint.config.luau"]:find(rules .. entry.name, 1, true) ~= nil):toBe(true)
			end
		end
		expect(files["STATE.md"]:find("](STRATEGY.md)", 1, true) ~= nil):toBe(true)
		expect(files["OPERATOR.md"]:find("/blob/v9.9.9/docs/api.md#operator-brief", 1, true) ~= nil):toBe(true)
		expect(files["pkg.luau"]:find('rev = "v9.9.9"', 1, true) ~= nil):toBe(true)
		expect(files[".config.luau"]:find("./.lpm/execute@v9.9.9", 1, true) ~= nil):toBe(true)
		expect(files["rokit.toml"]:find(fs.readFileToString("rokit.toml"), 1, true)):toBe(1)
		expect(files["rokit.toml"]:find("rojo-rbx/rojo@", 1, true) ~= nil):toBe(true)
		expect(files[".github/pull_request_template.md"]):toBe(fs.readFileToString(".github/pull_request_template.md"))
		expect(pcall(Scaffold.plan, "main", fs.readFileToString)):toBe(false)
	end)

	local packageRoot = ".lpm/execute@" .. string.rep("a", 40)
	local lute = tostring(process.execPath())
	local tool = packageRoot .. "/tools/scaffold-product.luau"
	local function product(body: (string, (...string) -> string) -> ())
		Temporary.run(Temporary.root(), "product", function(repo)
			local listed = process.run({ lute, "pkg", "publish", "--list" })
			assert(listed.ok, listed.stderr)
			for path in listed.stdout:gmatch("[^\r\n]+") do
				if path ~= "PUBLISHED_README.md" then
					local full = repo .. "/" .. packageRoot .. "/" .. path
					fs.createDirectory(assert(full:match("^(.*)/")), { makeParents = true })
					fs.copy(path, full)
				end
			end
			local function run(...: string): string
				local result = process.run({ ... }, { cwd = repo })
				assert(result.ok, result.stdout .. result.stderr)
				return result.stdout
			end
			run(lute, "run", tool, ".")
			run("git", "init", "-b", "main")
			body(repo, run)
			return true
		end)
	end

	test.it("checks the packaged scaffold, rejects source violations and runs product specs", function()
		product(function(repo, run)
			local verify = Packages.directory("verify")
			run("cp", "-R", tostring(process.cwd()) .. "/" .. verify, verify)
			local entry = '%s = { name = "%s", sourceKind = "path", source = "%s", installPath = "" }'
			fs.writeStringToFile(
				repo .. "/pkg.lock.luau",
				("return { packages = { %s, %s } }\n"):format(
					entry:format("execute", "execute", packageRoot),
					entry:format("verify", "verify", verify)
				)
			)
			run(lute, "run", packageRoot .. "/tools/package-skills.luau")
			run("git", "add", ".")
			local check = "tools/check.luau"
			expect(run(lute, "run", check):find("cold-context", 1, true) ~= nil):toBe(true)
			local function reject(path: string, source: string, message: string)
				fs.writeStringToFile(repo .. "/" .. path, source)
				local result = process.run({ lute, "run", check }, { cwd = repo })
				local output = result.stdout .. result.stderr
				assert(not result.ok and output:find(message, 1, true), output)
				fs.remove(repo .. "/" .. path)
			end
			local backlog = fs.readFileToString(repo .. "/BACKLOG.md")
			reject("BACKLOG.md", backlog .. "\nSee the [missing guide](MISSING.md).\n", "broken-link MISSING.md")
			fs.writeStringToFile(repo .. "/BACKLOG.md", backlog)
			local state = fs.readFileToString(repo .. "/STATE.md")
			fs.writeStringToFile(repo .. "/STATE.md", (state:gsub("%(%[date%]%)", "(2026-01-02)")))
			reject("probe.luau", "--!strict\n-- explanation\nreturn 1\n", "prohibited comment")
			reject("probe.luau", "--!strict\nreturn 1 :: number\n", "type casts are forbidden")
			reject("probe.lua", "return 1\n", "requires --!strict")
			reject("probe.luau", "--!strict\nlocal n: any = 1\nreturn n\n", "explicit any is forbidden")
			reject("probe.luau", "--!strict\nreturn     1\n", "stylua")
			reject("probe.luau", "--!strict\nreturn _G\n", "global_table_usage")
			reject("probe.luau", "--!strict\nlocal n: number = true\nreturn n\n", "TypeError")
			local spec = [[--!strict

local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.it("probe case", function()
		test.expect(1):toBe(2)
	end)
end
]]
			reject("tools/probe.verify.luau", spec, "probe case")
			fs.writeStringToFile(repo .. "/tools/probe.verify.luau", (spec:gsub("toBe%(2%)", "toBe(1)")))
			expect(run(lute, "run", check):find("probe case", 1, true) ~= nil):toBe(true)
		end)
	end)

	test.it("runs the packaged scaffold, burn-down, seat and report reader in a fresh checkout", function()
		product(function(repo, run)
			fs.writeStringToFile(repo .. "/BACKLOG.md", "keep")
			expect(run(lute, "run", tool, "."):find("kept BACKLOG.md", 1, true) ~= nil):toBe(true)
			expect(fs.readFileToString(repo .. "/BACKLOG.md")):toBe("keep")
			run(
				"git",
				"-c",
				"user.name=voidmeld",
				"-c",
				"user.email=158495725+voidmeld@users.noreply.github.com",
				"commit",
				"--allow-empty",
				"-m",
				"fixture"
			)
			run("git", "update-ref", "refs/remotes/origin/main", "HEAD")
			run(lute, "run", packageRoot .. "/tools/check-links.luau")
			local summary = run(lute, "run", "tools/burndown.luau")
			expect(summary:find("unmeasured 1", 1, true) ~= nil):toBe(true)
			expect(run(lute, "run", packageRoot .. "/tools/checklist-burndown.luau", "--check", "ACCEPTANCE.md")):toBe(
				summary
			)
			local function seat(): string
				return run(lute, "run", "tools/seat.luau")
			end
			expect(seat():match("^Next\n  (.-) %->")):toBe("P-01 unmeasured")
			fs.writeStringToFile(repo .. "/inbox", "check the motion clips")
			local message = process.run({ lute, "run", "tools/seat.luau" }, {
				cwd = repo,
				env = { PRODUCT_SUPERVISOR_INBOX = "inbox" },
			})
			expect(message.stdout:match("^Next\n  (.-) %->")):toBe("message: check the motion clips")
			expect(fs.readFileToString(repo .. "/inbox")):toBe("check the motion clips")
			run(lute, "run", "tools/lanes.luau", "status")
			local state = repo .. "/.ops/lanes/"
			for _, name in { "reports", "land-queue", "doing" } do
				fs.createDirectory(state .. name, { makeParents = true })
			end
			fs.writeStringToFile(state .. "reports/alpha.txt", "ready")
			fs.writeStringToFile(state .. "land-queue/1-beta.running", "")
			fs.writeStringToFile(state .. "doing/gamma.txt", "brief")
			expect(seat():match("^Next\n  (.-) %->")):toBe("unread report: alpha")
			expect(run(lute, "run", "tools/lanes.luau", "read", "alpha")):toBe("ready\n")
			expect(seat():match("^Next\n  (.-) %->")):toBe("beta: its landing process is gone")
			fs.remove(state .. "land-queue/1-beta.running")
			expect(seat():match("^Next\n  (.-) %->")):toBe("gamma: no worktree")
			fs.writeStringToFile(repo .. "/ACCEPTANCE.md", "")
			expect(process.run({ lute, "run", "tools/burndown.luau" }, { cwd = repo }).ok):toBe(false)
		end)
	end)
end
