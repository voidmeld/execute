--!strict

export type File = { path: string, text: string }
export type Host = {
	exists: (path: string) -> boolean,
	write: (path: string, text: string) -> (),
}

local Scaffold = {}
local documents = { "AGENTS", "STRATEGY", "STATE", "OPERATOR", "BACKLOG", "FEATURES", "ACCEPTANCE" }
local verify = "v0.19.0"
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
	"| Check a change or a workflow | `rg -n 'check-' tools/check.luau` | [Check](tools/check.luau), [agentic policy](tools/agentic.policy), [product kit](docs/api/product-kit.md#product-kit) |",
	"",
}, "\n")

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
		local text = (read(name .. ".template.md") .. (if name == "AGENTS" then routes else ""))
			:gsub("%.template%.md%)", ".md)")
			:gsub("%]%(%s*docs/", "](" .. base .. "docs/")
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
	local function template(path: string): string
		if ecosystem and path == "lint.config.luau" then
			return read("extensions/roblox/ecosystem/lint.config.luau")
		end
		return (read("templates/product/" .. path):gsub("<rev>", rev):gsub("<verify>", verify))
	end
	for _, path in
		{
			"OWNER.md",
			"stylua.toml",
			"lint.config.luau",
			"tools/agentic.policy",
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
	add("pkg.luau", template("manifest.luau"))
	add(".config.luau", (template("config.luau"):gsub("<sdk>", sdk)))
	add("rokit.toml", rokit .. 'rojo = "rojo-rbx/rojo@7.7.1"\n')
	add(".gitignore", ".lpm/\n.lute/\n.ops/\n!/.claude/\n/.claude/*\n!/.claude/skills/\n")
	add("CLAUDE.md", "@AGENTS.md\n")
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
