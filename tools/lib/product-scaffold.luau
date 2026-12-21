--!strict

local Pins = require("../../extensions/roblox/ecosystem/pins")

export type File = { path: string, text: string }
export type Host = {
	exists: (path: string) -> boolean,
	write: (path: string, text: string) -> (),
}

local Scaffold = {}
local documents = { "AGENTS", "STRATEGY", "STATE", "OPERATOR", "BACKLOG", "FEATURES", "ACCEPTANCE" }
local ecosystemFiles = {
	"default.project.json",
	"docs/ASSETS.md",
	"docs/PLACE.md",
	"generate/briefs/briefs.verify.luau",
	"generate/briefs/example-crate.generate.luau",
	"scenarios/boot.luau",
	"scenarios/boot.lute.verify.luau",
	"src/client/main.client.luau",
	"src/server/main.server.luau",
	"src/shared/Starter.luau",
	"src/shared/Starter.verify.luau",
	"tools/place-boot.luau",
	"tools/roblox-types.lock.luau",
}
local ecosystemRoute =
	"| Change the place or an asset | `rg -n 'path' default.project.json` | [Place](docs/PLACE.md), [asset rules](docs/ASSETS.md) |\n"
local seat = "lute run tools/seat.luau"
local routes = table.concat({
	"",
	"## Where things are",
	"",
	"| Task | Search from the root | Owner |",
	"| --- | --- | --- |",
	"| Take the seat | `rg -n '^## ' STATE.md OPERATOR.md` | [Strategy](STRATEGY.md), [state](STATE.md), [operator handoff](OPERATOR.md), [seat](tools/seat.luau), [lanes](tools/lanes.luau), [landing](tools/land.luau) |",
	"| Choose work | `rg -n -F -- '- [ ]' BACKLOG.md OWNER.md` | [Backlog](BACKLOG.md), [owner decisions](OWNER.md), [feature map](FEATURES.md) |",
	"| Prove a user promise | `rg -n 'P-' ACCEPTANCE.md` | [Acceptance ledger](ACCEPTANCE.md), [burn-down](tools/burndown.luau) |",
	"| Check a change or a workflow | `rg -n 'check-' tools/check.luau` | [Check](tools/check.luau), [agentic policy](tools/agentic.policy), [product kit](../docs/api/product-kit.md#product-kit) |",
	"",
}, "\n")

local function entry(name: string, source: string, rev: string): string
	return ('\t\t\t%s = {\n\t\t\t\tsourceKind = "github",\n\t\t\t\tsource = "%s",\n\t\t\t\trev = "%s",\n\t\t\t},\n'):format(
		name,
		source,
		rev
	)
end

function Scaffold.plan(rev: string, read: (string) -> string, ecosystem: boolean?): { File }
	assert(
		rev:match("^v%d+%.%d+%.%d+$") or (#rev == 40 and rev:match("^%x+$")),
		"use --execute=<release tag or full commit>"
	)
	local files: { File } = {}
	local function add(path: string, content: string)
		table.insert(files, { path = path, text = content })
	end
	local base = "https://github.com/voidmeld/execute/blob/" .. rev .. "/"
	for _, name in documents do
		local tail = if name ~= "AGENTS" then "" elseif ecosystem then routes .. ecosystemRoute else routes
		local text = (read("templates/" .. name .. ".template.md") .. tail)
			:gsub("%.template%.md%)", ".md)")
			:gsub("%]%(%s*%.%./docs/", "](" .. base .. "docs/")
			:gsub("<operator command>", seat)
			:gsub("<fast guardrail command>", "lute run tools/check.luau")
			:gsub("%[operator command%]", seat)
			:gsub("%[state file path%]", "[STATE.md](STATE.md)")
			:gsub("%[repository checklist path%]", "[OWNER.md](OWNER.md)")
			:gsub("`lanes ", "`lute run tools/lanes.luau ")
		if name == "OPERATOR" then
			text = text:gsub("%[command%]", seat)
		end
		add(name .. ".md", text)
	end
	local names: { string } = {}
	for name in Pins do
		table.insert(names, name)
	end
	table.sort(names)
	local function fill(text: string): string
		local filled = text:gsub("<rev>", rev)
		for _, name in names do
			filled = filled:gsub("<" .. name .. ">", Pins[name].rev)
		end
		return filled
	end
	local function template(path: string): string
		if ecosystem and path == "lint.config.luau" then
			return read("extensions/roblox/ecosystem/lint.config.luau")
		end
		return fill(read("templates/product/" .. path))
	end
	for _, path in
		{
			"OWNER.md",
			"stylua.toml",
			"lint.config.luau",
			"tools/check.luau",
			"tools/burndown.luau",
			"tools/lanes.luau",
			"tools/land.luau",
			"tools/seat.luau",
		}
	do
		add(path, template(path))
	end
	local rokit = read("rokit.toml")
	local sdk = assert(rokit:match('lute%s*=%s*"[^"@]+@(%d+%.%d+%.%d+)'), "restore the Lute pin in rokit.toml")
	local manifest, config, policy =
		template("manifest.luau"), template("config.luau"), template("tools/agentic.policy")
	if ecosystem then
		local groups = { [false] = {}, [true] = { entry("execute", "https://github.com/voidmeld/execute", rev) } }
		local aliases: { string } = {}
		for _, name in names do
			local pin = Pins[name]
			table.insert(groups[pin.dev], entry(name, pin.source, pin.rev))
			if name ~= "verify" then
				table.insert(aliases, ('\t\t\t%s = "./.lpm/%s@%s",\n'):format(name, name, pin.rev))
			end
		end
		table.sort(groups[true])
		manifest = "--!strict\n\nreturn {\n\tpackage = {\n\t\tdependencies = {\n"
			.. table.concat(groups[false])
			.. "\t\t},\n\t\tdev_dependencies = {\n"
			.. table.concat(groups[true])
			.. "\t\t},\n\t},\n}\n"
		config = config:gsub("\t\t\tverify = ", table.concat(aliases) .. "\t\t\tverify = ")
		local lines = { "doc docs/ASSETS.md", "doc docs/PLACE.md" }
		for _, name in { "compose", "facet-critique-ui", "facet-use-facet", "generate", "play" } do
			table.insert(lines, "skill .agents/skills/" .. name .. "/SKILL.md")
			table.insert(lines, "skill .claude/skills/" .. name .. "/SKILL.md")
		end
		for _, path in ecosystemFiles do
			table.insert(lines, "target " .. path)
			local source = "templates/product/ecosystem/" .. path
			add(path, fill(read(if path:match("%.json$") then source else source .. ".template")))
		end
		policy = policy:gsub("^budget %d+", "budget 4608") .. table.concat(lines, "\n") .. "\n"
	end
	add("tools/agentic.policy", policy)
	add("pkg.luau", manifest)
	add(".config.luau", (config:gsub("<sdk>", sdk)))
	add("rokit.toml", rokit)
	add(".gitignore", ".lpm/\n.lute/\n.ops/\n!/.claude/\n/.claude/*\n!/.claude/skills/\n")
	add("CLAUDE.md", "@AGENTS.md\n")
	add(".github/workflows/ci.yml", read("templates/product/ci.yml"))
	local pr = ".github/pull_request_template.md"
	add(pr, read(pr))
	return files
end

function Scaffold.write(files: { File }, host: Host): { string }
	local kept: { string } = {}
	for _, file in files do
		if host.exists(file.path) then
			table.insert(kept, file.path)
		else
			host.write(file.path, file.text)
		end
	end
	return kept
end

return table.freeze(Scaffold)
