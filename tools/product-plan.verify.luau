--!strict
local Fixtures = require("./test-fixtures")
local Bdd = require("@verify/src/bdd")
local Packages = require("./lib/packages")
local Pins = require("../extensions/roblox/ecosystem/pins")
local Policy = require("./lib/product-lint")
local Repin = require("./lib/repin")
local Scaffold = require("./lib/product-scaffold")
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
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
		Fixtures.expectContains(
			check,
			'tools .. "check-bloat.luau", "tools/bloat.policy" }',
			'tools .. "check-features.luau", "ACCEPTANCE.md", "FEATURES.md", "features/" }'
		)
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
		Fixtures.expectContains(
			project,
			'".lpm/play@' .. Pins.play.rev .. '/src"',
			'".lpm/facet@' .. Pins.facet.rev .. '"',
			'".lpm/compose@' .. Pins.compose.rev .. '/src"'
		)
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
end
