--!strict

local Bdd = require("@verify/src/bdd")
local Packages = require("./lib/packages")
local Pins = require("../extensions/roblox/ecosystem/pins")
local Policy = require("./lib/product-lint")
local Repin = require("./lib/repin")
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
		expect(policy:find("\nroot AGENTS.md\ncold CLAUDE.md\n", 1, true) ~= nil):toBe(true)
		expect(files["CLAUDE.md"]):toBe("@AGENTS.md\n")
		expect(files[".gitignore"]):toBe(".lpm/\n.lute/\n.ops/\n!/.claude/\n/.claude/*\n!/.claude/skills/\n")
		for _, text in { "`.ops/evidence/<run>/`", "`checkpoints/`", "`motion/`", "cite that run name" } do
			expect(files["ACCEPTANCE.md"]:find(text, 1, true) ~= nil):toBe(true)
		end
		expect(policy:match("^budget %d+\n") ~= nil):toBe(true)
		expect(files["AGENTS.md"]:find("\n## Where things are\n", 1, true) ~= nil):toBe(true)
		local check = files["tools/check.luau"]
		expect(check:find('tools .. "check-agentic.luau", "tools/agentic.policy" }', 1, true) ~= nil):toBe(true)
		expect(check):toContain('tools .. "check-bloat.luau", "tools/bloat.policy" }')
		expect(check):toContain('tools .. "check-features.luau", "ACCEPTANCE.md", "FEATURES.md", "features/" }')
		expect(files["AGENTS.md"]:find("lute run tools/seat.luau", 1, true) ~= nil):toBe(true)
		expect(files["AGENTS.md"]:find("lute run tools/check.luau", 1, true) ~= nil):toBe(true)
		local verify = Packages.directory("verify")
		expect(files[".config.luau"]:find(verify, 1, true) ~= nil):toBe(true)
		for _, setting in { 'languagemode = "strict"', "typeerrors = true", "linterrors = true" } do
			expect(files[".config.luau"]:find(setting, 1, true) ~= nil):toBe(true)
		end
		expect(files[".config.luau"]:match("%l%u%l+ = ")):toBeNil()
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
		expect(files["OPERATOR.md"]:find("/blob/v9.9.9/docs/api/operator.md#operator-brief", 1, true) ~= nil):toBe(true)
		for _, name in { "OPERATOR", "STATE" } do
			expect(files[name .. ".md"]:find("/blob/v9.9.9/docs/quality-loop.md#solo-mode)", 1, true) ~= nil):toBe(true)
		end
		expect(files["STATE.md"]:find("Implementation: [solo, hands or delegated]", 1, true) ~= nil):toBe(true)
		expect(files["STATE.md"]:find("`lute run tools/lanes.luau mode`", 1, true) ~= nil):toBe(true)
		expect(policy:find("\ntarget tools/land.luau\n", 1, true) ~= nil):toBe(true)
		expect(files["tools/land.luau"]:find("Evidence.report", 1, true) ~= nil):toBe(true)
		expect(files["lint.config.luau"]:find("ecosystem", 1, true)):toBeNil()
		local features = files["FEATURES.md"]
		expect(features:find("| Main source | Acceptance rows | Covering check |", 1, true) ~= nil):toBe(true)
		expect(features:find("| P-01 |", 1, true) ~= nil):toBe(true)
		expect(features:find("](ACCEPTANCE.md)", 1, true) ~= nil):toBe(true)
		expect(features:find("/blob/v9.9.9/docs/api/product-kit.md#feature-map)", 1, true) ~= nil):toBe(true)
		expect(files["ACCEPTANCE.md"]:find("Priority then runs in link order", 1, true) ~= nil):toBe(true)
		expect(files["tools/lanes.luau"]:find('defaultMode = "solo"', 1, true) ~= nil):toBe(true)
		expect(files["pkg.luau"]:find('rev = "v9.9.9"', 1, true) ~= nil):toBe(true)
		expect(files[".config.luau"]:find("./.lpm/execute@v9.9.9", 1, true) ~= nil):toBe(true)
		expect(files["rokit.toml"]:find(fs.readFileToString("rokit.toml"), 1, true)):toBe(1)
		expect(files["rokit.toml"]:find("rojo-rbx/rojo@", 1, true) ~= nil):toBe(true)
		expect(files[".github/pull_request_template.md"]):toBe(fs.readFileToString(".github/pull_request_template.md"))
		expect(pcall(Scaffold.plan, "main", fs.readFileToString, nil)):toBe(false)
		expect(files[".github/workflows/ci.yml"]):toContain("lute run tools/check.luau")
		expect(check:find('tools .. "check-links.luau" }', 1, true) ~= nil):toBe(true)
		expect(check:find("execute@", 1, true)):toBe(nil)
		expect(files["default.project.json"]):toBe(nil)
		expect(files["OPERATOR.md"]):toContain(
			"[seat](tools/seat.luau), [lanes](tools/lanes.luau) and [landing](tools/land.luau)"
		)
		expect(files["AGENTS.md"]:find("## Domain expertise", 1, true)):toBe(nil)
		expect(files["AGENTS.md"]):toContain("and its domain expertise sources")
		expect(files["STATE.md"]):toContain("## Domain expertise")
		expect(#files["AGENTS.md"] < 3000):toBe(true)
		expect(files["AGENTS.md"]):toContain("[policy](tools/agentic.policy), [size limits](tools/bloat.policy) |")
	end)

	test.it("reads the Roblox definitions from the release that the type checker is pinned at", function()
		local pinned = assert(fs.readFileToString("rokit.toml"):match('luau%-lsp@([%d.]+)"'))
		local lock = fs.readFileToString("templates/product/ecosystem/tools/roblox-types.lock.luau.template")
		expect(lock):toContain("/luau-lsp/" .. pinned .. "/")
	end)

	test.it("keeps every scaffolded pin within the formatter's width at a full commit", function()
		local commit = string.rep("b", 40)
		for _, ecosystem in { false, true } do
			for _, file in Scaffold.plan(commit, fs.readFileToString, ecosystem) do
				if file.path == "pkg.luau" or file.path == ".config.luau" then
					local swapped = file.text:gsub('"v%d+%.%d+%.%d+"', '"' .. commit .. '"')
					for line in swapped:gmatch("[^\n]+") do
						local _, tabs = line:gsub("\t", "")
						expect(#line + tabs * 3 <= 120):toBe(true)
					end
				end
			end
		end
	end)

	test.it("plans an ecosystem project with one pin source, a place, proof, assets and routed docs", function()
		local files: { [string]: string } = {}
		for _, file in Scaffold.plan("v9.9.9", fs.readFileToString, true) do
			expect(files[file.path]):toBe(nil)
			files[file.path] = file.text
		end
		local manifest = Repin.pins(files["pkg.luau"])
		local runtime = assert(files["pkg.luau"]:match("\n\t\tdependencies = {(.-)\n\t\t},"))
		for name, pin in Pins do
			expect(manifest[name].rev):toBe(pin.rev)
			expect(manifest[name].source):toBe(pin.source)
			expect(runtime:find("\n\t\t\t" .. name .. " = {", 1, true) == nil):toBe(pin.dev)
			expect(files[".config.luau"]):toContain(('%s = "./.lpm/%s@%s"'):format(name, name, pin.rev))
		end
		expect(manifest.execute.rev):toBe("v9.9.9")
		expect(runtime:find("execute = {", 1, true)):toBe(nil)
		local project = files["default.project.json"]
		expect(project):toContain('".lpm/play@' .. Pins.play.rev .. '/src"')
		expect(project):toContain('".lpm/facet@' .. Pins.facet.rev .. '"')
		expect(project):toContain('".lpm/compose@' .. Pins.compose.rev .. '/src"')
		expect(select(2, project:gsub("compose@", ""))):toBe(1)
		expect(project):toContain('"**/checks/**"')
		expect(project:find("<", 1, true)):toBe(nil)
		expect(Policy.rojoRuntimePaths(project)):toEqual({ "src/client", "src/server", "src/shared" })
		local policy = files["tools/agentic.policy"]
		expect(policy:match("^budget (%d+)\n")):toBe("4096")
		for path, text in files do
			if path:match("^docs/") then
				expect(policy):toContain("\ndoc " .. path .. "\n")
				expect(text:find("<%l+>")):toBe(nil)
			end
			if path:match("^src/") or path:match("^scenarios/") or path:match("^generate/") then
				expect(policy):toContain("\ntarget " .. path .. "\n")
				expect(text:sub(1, 9)):toBe("--!strict")
			end
		end
		expect(files["AGENTS.md"]):toContain("[size limits](tools/bloat.policy), [place](docs/PLACE.md) |")
		expect(files["AGENTS.md"]:find("<place>", 1, true)):toBe(nil)
		expect(files["docs/PLACE.md"]):toContain("[asset rules](ASSETS.md)")
		expect(files["docs/PLACE.md"]):toContain("/blob/v9.9.9/extensions/roblox/docs/ECOSYSTEM.md")
		expect(files["docs/PLACE.md"]):toContain("/verify/blob/" .. Pins.verify.rev .. "/docs/scenarios.md")
		for _, profile in { "phone_portrait", "phone_landscape", "desktop", "console" } do
			expect(files["scenarios/boot.luau"]):toContain('"' .. profile .. '"')
		end
		expect(files["src/server/main.server.luau"]):toContain('Play.roblox["remote-admission"]')
		expect(files["src/server/main.server.luau"]):toContain("profile_session.create")
		expect(files["src/client/main.client.luau"]):toContain("Facet.app(")
		expect(files["lint.config.luau"]):toContain("Ecosystem.rulepaths")
		expect(files["tools/place-boot.luau"]):toContain("Roblox.bootPlace")
		expect(files["generate/briefs/example-crate.generate.luau"]):toContain("Generate.brief(")
	end)

	local packageRoot = ".lpm/execute@" .. string.rep("a", 40)
	local lute = tostring(process.execPath())
	local tool = packageRoot .. "/tools/scaffold-product.luau"
	local function product(body: (string, (...string) -> string) -> ())
		Temporary.run(Temporary.root(), "product", function(home)
			local repo = home .. "/repo"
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
	local function install(repo: string, run: (...string) -> string)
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
	end

	test.it("opts into installed ecosystem rules without importing unrelated or stale packages", function()
		product(function(repo, run)
			install(repo, run)
			local config = repo .. "/lint.config.luau"
			fs.remove(config)
			run("cp", packageRoot .. "/extensions/roblox/ecosystem/lint.config.luau", "lint.config.luau")
			expect(fs.readFileToString(config)):toContain("Ecosystem.rulepaths")
			run("git", "add", ".")
			expect(run(lute, "run", "tools/check.luau")):toContain("Product checks passed")
			local aliases, manifest = repo .. "/.config.luau", repo .. "/pkg.luau"
			local bindings = fs.readFileToString(aliases)
			local pins = fs.readFileToString(manifest)
			local verify = Packages.directory("verify") .. "/src/checks/lint-rules/"
			local expected = {}
			for _, entry in fs.listDirectory(verify) do
				table.insert(expected, verify .. entry.name)
			end
			for index, source in
				{ "voidmeld/compose", "josha/Facet", "voidmeld/play", "voidmeld/generate", "other/repo" }
			do
				local name = "dep" .. index
				local mount = if index == 2 then "packages/" .. name else ".lpm/" .. name .. "@v1"
				local folder = mount .. (if index == 2 then "/checks/lint-rules/" else "/src/checks/lint-rules/")
				bindings = bindings:gsub("aliases = {", "aliases = { " .. name .. ' = "./' .. mount .. '",')
				local pin = name .. ' = { source = "https://github.com/' .. source .. '", rev = "v1" },'
				if index == 1 then
					pins = pins:gsub("package = {", "package = { dev_dependencies = { " .. pin .. " },")
				else
					pins = pins:gsub("\n\t\tdependencies = {", "\n\t\tdependencies = { " .. pin)
				end
				fs.createDirectory(repo .. "/" .. folder, { makeParents = true })
				fs.writeStringToFile(
					repo .. "/" .. folder .. "../lint-finding.luau",
					fs.readFileToString(verify .. "../lint-finding.luau")
				)
				for _, suffix in { "first", "second" } do
					local rule = folder .. name .. suffix .. ".luau"
					local fixture = fs.readFileToString(verify .. "global_table_usage.luau")
					fs.writeStringToFile(repo .. "/" .. rule, (fixture:gsub("global_table_usage", name .. suffix)))
					if index < 5 then
						table.insert(expected, rule)
					end
				end
			end
			fs.writeStringToFile(aliases, bindings)
			fs.writeStringToFile(manifest, pins)
			fs.createDirectory(repo .. "/.lpm/dep1@v0/src/checks/lint-rules", { makeParents = true })
			fs.writeStringToFile(repo .. "/.lpm/dep1@v0/src/checks/lint-rules/stale.luau", "error('stale')")
			fs.writeStringToFile(
				repo .. "/list.luau",
				'print(table.concat(require("./lint.config").lute.lint.rulepaths, "\\n"))'
			)
			table.sort(expected)
			expect(run(lute, "run", "list.luau")):toBe(table.concat(expected, "\n") .. "\n")
			fs.writeStringToFile(repo .. "/probe.luau", "--!strict\nreturn _G\n")
			local lint = process.run({ lute, "lint", "-c", "lint.config.luau", "probe.luau" }, { cwd = repo })
			local output = lint.stdout .. lint.stderr
			expect(output):toContain("dep1first")
			expect(output):toContain("dep2second")
			expect(output):toContain("global_table_usage")
			fs.writeStringToFile(aliases, (bindings:gsub("dep1@v1", "dep1@v0")))
			local stale = process.run({ lute, "run", "list.luau" }, { cwd = repo })
			expect(stale.ok):toBe(false)
			expect(stale.stderr):toContain("bind @dep1")
		end)
	end)

	test.it("checks the packaged scaffold, rejects source violations and runs product specs", function()
		product(function(repo, run)
			install(repo, run)
			run("git", "add", ".")
			local check = "tools/check.luau"
			local clean = run(lute, "run", check)
			local charged = 0
			for _, name in { "execute-operate", "verify" } do
				local shared = fs.readFileToString(repo .. "/.agents/skills/" .. name .. "/SKILL.md")
				local pointer = fs.readFileToString(repo .. "/.claude/skills/" .. name .. "/SKILL.md")
				local description = assert(shared:match("\ndescription: ([^\n]+)\n"))
				expect(pointer:match("\ndescription: ([^\n]+)\n")):toBe(description)
				charged += #description
			end
			local cold = #fs.readFileToString(repo .. "/AGENTS.md") + #fs.readFileToString(repo .. "/CLAUDE.md")
			expect(
				clean:find(
					("cold-context %d/4096 bytes with .agents/skills descriptions %d\n"):format(cold + charged, charged),
					1,
					true
				) ~= nil
			):toBe(true)
			fs.writeStringToFile(repo .. "/global-ignore", ".claude/\n")
			local function ignored(path: string): boolean
				local argv =
					{ "git", "-c", "core.excludesFile=" .. repo .. "/global-ignore", "check-ignore", "-q", path }
				return process.run(argv, { cwd = repo }).ok
			end
			expect(ignored(".claude/skills/verify/SKILL.md")):toBe(false)
			expect(ignored(".claude/settings.local.json")):toBe(true)
			expect(run("git", "ls-files", ".claude", "CLAUDE.md")):toBe(
				".claude/skills/execute-operate/SKILL.md\n.claude/skills/verify/SKILL.md\nCLAUDE.md\n"
			)
			fs.remove(repo .. "/global-ignore")
			expect(clean:find("feature map: 1 features, without scenario 1, findings 0", 1, true) ~= nil):toBe(true)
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
			local ledger = fs.readFileToString(repo .. "/ACCEPTANCE.md")
			local map = fs.readFileToString(repo .. "/FEATURES.md")
			local grown = ledger .. "| P-02 | Jump | 1 m | new: jump | unmeasured |\n"
			local _, rows = grown:gsub("\n", "\n")
			reject("ACCEPTANCE.md", grown, ("ACCEPTANCE.md:%d: P-02 appears in no feature row"):format(rows))
			reject("ACCEPTANCE.md", grown, "tools/check-features.luau ACCEPTANCE.md FEATURES.md features/")
			fs.writeStringToFile(repo .. "/ACCEPTANCE.md", grown)
			local pillar =
				"# Play\n\n| Feature | Main source | Acceptance rows | Covering check |\n| --- | --- | --- | --- |\n"
			fs.createDirectory(repo .. "/features")
			reject(
				"features/play.md",
				pillar .. "| Jump | `src/jump.luau` | P-02, P-03 | none |\n",
				"P-03, which the ledger"
			)
			reject(
				"features/play.md",
				pillar .. "| Jump | `src/jump.luau` | P-02 | none |\n",
				"src/jump.luau, which does not"
			)
			fs.writeStringToFile(repo .. "/features/play.md", pillar .. "| Jump | `tools/check.luau` | P-02 | none |\n")
			fs.writeStringToFile(repo .. "/FEATURES.md", map .. "\nSee the [play pillar](features/play.md).\n")
			local policy = fs.readFileToString(repo .. "/tools/agentic.policy")
			fs.writeStringToFile(repo .. "/tools/agentic.policy", policy .. "doc features/play.md\n")
			expect(
				run(lute, "run", check):find("feature map: 2 features, without scenario 2, findings 0", 1, true) ~= nil
			):toBe(true)
			local state = fs.readFileToString(repo .. "/STATE.md")
			fs.writeStringToFile(repo .. "/STATE.md", (state:gsub("%(%[date%]%)", "(2026-01-02)")))
			reject("probe.luau", "--!strict\n-- explanation\nreturn 1\n", "prohibited comment")
			fs.writeStringToFile(
				repo .. "/probe.luau",
				"--!strict\n-- lute-lint-global-ignore(play_boundaries)\nreturn 1\n"
			)
			expect(run(lute, "run", check):find("Product checks passed", 1, true) ~= nil):toBe(true)
			fs.remove(repo .. "/probe.luau")
			reject("probe.luau", "--!strict\nreturn 1 :: number\n", "type casts are forbidden")
			reject("probe.luau", "--!strict\n" .. ("\n"):rep(500), "probe.luau:1: file-ceiling 501 lines exceed 500")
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

	test.it("gates a packaged landing on the lane diff, summary and nonempty evidence files", function()
		product(function(repo, run)
			local land = repo .. "/tools/land.luau"
			fs.writeStringToFile(
				land,
				(fs.readFileToString(land):gsub("requireEvidence = false", "requireEvidence = true"))
			)
			run("git", "config", "user.name", "voidmeld")
			run("git", "config", "user.email", "158495725+voidmeld@users.noreply.github.com")
			run("git", "config", "commit.gpgSign", "false")
			run("git", "add", ".")
			run("git", "commit", "-qm", "scaffold")
			run("git", "update-ref", "refs/remotes/origin/main", "HEAD")
			run("git", "switch", "-qc", "lane/panel")
			fs.createDirectory(repo .. "/src/ui", { makeParents = true })
			fs.writeStringToFile(repo .. "/src/ui/a [1].lua", "return cameraPosition\n")
			run("git", "add", "src")
			run("git", "commit", "-qm", "panel")
			run("git", "switch", "-q", "main")
			local function refuse(message: string)
				local result = process.run({ lute, "run", "tools/land.luau", "enqueue", "panel" }, { cwd = repo })
				assert(
					not result.ok and (result.stdout .. result.stderr):find(message, 1, true),
					result.stdout .. result.stderr
				)
			end
			refuse("no report")
			local reports = repo .. "/.ops/lanes/reports"
			fs.createDirectory(reports, { makeParents = true })
			local report = reports .. "/panel.txt"
			local summary =
				"Verdict: ready\nCommits: a\nChecks: spec 0\nFrames: attached\nUnproven: none\nNext: review\n"
			fs.writeStringToFile(report, (summary:gsub("ready", "ready later")))
			refuse("Verdict:")
			fs.writeStringToFile(report, summary)
			refuse("interface change in src/ui/a [1].lua")
			local folder = repo .. "/.ops/evidence/panel/"
			fs.createDirectory(folder .. "console.jpg", { makeParents = true })
			for _, name in { "desktop", "phone-portrait", "phone_landscape", "desktop_console" } do
				fs.writeStringToFile(folder .. name .. ".png", "frame")
			end
			fs.writeStringToFile(folder .. "console.png", "")
			refuse("console frame")
			fs.writeStringToFile(folder .. "console.png", "frame")
			refuse("motion clip")
			fs.writeStringToFile(folder .. "clip.mp4", "clip")
			refuse("Interface review:")
			fs.writeStringToFile(report, summary .. "Interface review: passed\nGamepad: passed\n")
			expect(run(lute, "run", "tools/land.luau", "enqueue", "panel")):toContain("QUEUED")
		end)
	end)

	test.it("works briefs in solo mode and lands only a change that passes the product check", function()
		product(function(repo, run)
			local home = assert(repo:match("^(.*)/repo$"))
			local origin, trees, state = home .. "/origin", repo .. "-worktrees", repo .. "/.ops/lanes/"
			install(repo, run)
			fs.createDirectory(home .. "/bin")
			fs.writeStringToFile(
				home .. "/bin/lute",
				('#!/bin/sh\nif [ "$1" = pkg ]; then exec cp -R "%s/.lpm" .lpm; fi\nexec "%s" "$@"\n'):format(
					repo,
					lute
				)
			)
			run("chmod", "+x", home .. "/bin/lute")
			local function command(cwd: string, ...: string): process.ProcessResult
				return process.run({ ... }, { cwd = cwd, env = { PATH = home .. "/bin:" .. (process.env.PATH or "") } })
			end
			local function git(cwd: string, ...: string): string
				local result = command(cwd, "git", ...)
				assert(result.ok, result.stdout .. result.stderr)
				return (result.stdout:gsub("%s+$", ""))
			end
			local function tool(name: string, ...: string): string
				local result = command(repo, "lute", "run", "tools/" .. name .. ".luau", ...)
				assert(result.ok, result.stdout .. result.stderr)
				return result.stdout
			end
			git(repo, "config", "user.name", "voidmeld")
			git(repo, "config", "user.email", "158495725+voidmeld@users.noreply.github.com")
			git(repo, "config", "commit.gpgSign", "false")
			git(repo, "config", "core.excludesFile", "/dev/null")
			git(repo, "add", ".")
			git(repo, "commit", "-qm", "scaffold")
			git(home, "init", "-q", "--bare", "-b", "main", origin)
			git(repo, "remote", "add", "origin", origin)
			git(repo, "push", "-q", "-u", "origin", "main")

			expect(tool("lanes", "mode")):toBe("solo\n")
			local delegated = command(repo, "lute", "run", "tools/lanes.luau", "mode", "delegated")
			expect(delegated.ok):toBe(false)
			expect(delegated.stderr:find("delegated mode needs a secondary harness", 1, true) ~= nil):toBe(true)
			expect(delegated.stderr:find("lute run tools/lanes.luau mode delegated", 1, true) ~= nil):toBe(true)
			expect(tool("lanes", "mode", "solo")):toBe("solo\n")
			expect(tool("seat"):find("\nDispatch\n  mode solo\n", 1, true) ~= nil):toBe(true)

			local function work(lane: string, path: string, source: string): (string, string)
				fs.createDirectory(state .. "queue", { makeParents = true })
				local brief = state .. "queue/" .. lane .. ".txt"
				fs.writeStringToFile(brief, "workbench: no\ncap: 30m\nmodel: heavy\nChange " .. path .. ".\n")
				tool("lanes", "admit", brief)
				expect(tool("lanes", "status"):find(lane .. "\tqueued\t", 1, true) ~= nil):toBe(true)
				expect(tool("lanes", "claim", lane)):toBe("CLAIMED " .. lane .. "\n")
				local tree = trees .. "/" .. lane
				expect(git(tree, "rev-parse", "HEAD")):toBe(git(repo, "rev-parse", "main"))
				expect(git(tree, "branch", "--show-current")):toBe("lane/" .. lane)
				expect(fs.exists(tree .. "/" .. packageRoot .. "/tools/lib/landing.luau")):toBe(true)
				fs.writeStringToFile(tree .. "/" .. path, source)
				git(tree, "add", ".")
				git(tree, "commit", "-qm", "Change " .. path)
				local commit = git(tree, "rev-parse", "HEAD")
				expect(tool("land", "enqueue", lane):match("^QUEUED %d+%-" .. lane .. "%.txt\n$") ~= nil):toBe(true)
				for _ = 1, 300 do
					tool("lanes", "tick")
					local results = if fs.exists(state .. "land-queue/results")
						then fs.readFileToString(state .. "land-queue/results")
						else ""
					local line = ("\n" .. results):match("\n[^\t\n]*%-" .. lane .. "\t([^\n]+)")
					if line then
						return commit, line
					end
					tool("lanes", "wait", "--block", "--timeout", "2")
				end
				error("no landing result for " .. lane, 0)
			end

			local landed, result = work("alpha", "tools/note.luau", '--!strict\n\nreturn { note = "alpha" }\n')
			expect(result):toBe("LANDED alpha " .. landed)
			expect(git(origin, "rev-parse", "main")):toBe(landed)
			expect(git(repo, "rev-parse", "HEAD")):toBe(landed)
			expect(fs.exists(repo .. "/tools/note.luau")):toBe(true)
			expect(fs.exists(trees .. "/alpha")):toBe(false)
			expect(git(repo, "branch", "--list", "lane/alpha")):toBe("")
			expect(tool("lanes", "wait"):find("LANDED alpha " .. landed, 1, true) ~= nil):toBe(true)

			local refused, failure = work("beta", "tools/bad.luau", "--!strict\n\nreturn     1\n")
			expect(failure:find("FAIL beta", 1, true)):toBe(1)
			expect(failure:find("Diff in tools/bad.luau", 1, true) ~= nil):toBe(true)
			expect(failure:find("rerun lute run tools/check.luau", 1, true) ~= nil):toBe(true)
			expect(git(origin, "rev-parse", "main")):toBe(landed)
			expect(git(repo, "rev-parse", "HEAD")):toBe(landed)
			expect(git(trees .. "/beta", "rev-parse", "HEAD")):toBe(refused)
			expect(fs.exists(state .. "doing/beta.txt")):toBe(true)
			expect(tool("seat"):find("then lute run tools/land.luau enqueue beta", 1, true) ~= nil):toBe(true)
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
			expect(seat():find("\nFeatures\n  feature map: 1 features, without scenario 1, findings 0", 1, true) ~= nil):toBe(
				true
			)
			local header, rows = fs.readFileToString(repo .. "/ACCEPTANCE.md"):match("^(.-)(| ID |.*)$")
			fs.createDirectory(repo .. "/acceptance")
			fs.writeStringToFile(repo .. "/acceptance/play.md", assert(rows))
			local more = rows:gsub("P%-01", "Q-01")
			fs.writeStringToFile(repo .. "/acceptance/rest.md", more)
			local index = assert(header) .. "- [Play](acceptance/play.md)\n- [Rest](acceptance/rest.md)\n"
			fs.writeStringToFile(repo .. "/ACCEPTANCE.md", index)
			local split = run(lute, "run", "tools/burndown.luau")
			expect(split):toBe(
				"acceptance/play.md: 1 rows, pass 0, source-pass 0, partial 0, fail 0, unmeasured 1, without scenario 1\n"
					.. "acceptance/rest.md: 1 rows, pass 0, source-pass 0, partial 0, fail 0, unmeasured 1, without scenario 1\n"
					.. "ACCEPTANCE.md: 2 rows, pass 0, source-pass 0, partial 0, fail 0, unmeasured 2, without scenario 2\n"
			)
			expect(run(lute, "run", packageRoot .. "/tools/checklist-burndown.luau", "--check", "ACCEPTANCE.md")):toBe(
				split
			)
			fs.remove(state .. "doing/gamma.txt")
			expect(seat():match("^Next\n  (.-) %->")):toBe("acceptance/rest.md:3: Q-01 appears in no feature row")
			fs.writeStringToFile(repo .. "/ACCEPTANCE.md", index .. "- [Gone](acceptance/gone.md)\n")
			local gone = process.run({ lute, "run", "tools/burndown.luau" }, { cwd = repo })
			expect(gone.ok):toBe(false)
			expect(
				gone.stdout:match("^(ACCEPTANCE%.md:%d+: links to acceptance/gone%.md, which does not resolve)\n")
					~= nil
			):toBe(true)
			expect(gone.stdout:find("\nFix the ledger, then rerun: lute run tools/burndown.luau\n", 1, true) ~= nil):toBe(
				true
			)
			fs.writeStringToFile(repo .. "/ACCEPTANCE.md", "")
			expect(process.run({ lute, "run", "tools/burndown.luau" }, { cwd = repo }).ok):toBe(false)
		end)
	end)
end
