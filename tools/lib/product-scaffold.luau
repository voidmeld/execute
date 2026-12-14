--!strict

export type File = { path: string, text: string }
export type Host = {
	exists: (path: string) -> boolean,
	write: (path: string, text: string) -> (),
}

local Scaffold = {}
local documents = { "AGENTS", "STRATEGY", "STATE", "OPERATOR", "BACKLOG", "FEATURES", "ACCEPTANCE" }
local verify = "v0.11.0"
local seat = "lute run tools/seat.luau"

function Scaffold.plan(rev: string, read: (string) -> string): { File }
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
		local text = read(name .. ".template.md")
			:gsub("%.template%.md%)", ".md)")
			:gsub("%]%(%s*docs/", "](" .. base .. "docs/")
			:gsub("<operator command>", seat)
			:gsub("<fast guardrail command>", "lute run tools/check.luau")
			:gsub("%[operator command%]", seat)
			:gsub("%[state file path%]", "[STATE.md](STATE.md)")
			:gsub("%[repository checklist path%]", "[OWNER.md](OWNER.md)")
		if name == "AGENTS" then
			text ..= "\n## Product CEO\n\nRead [strategy](STRATEGY.md) and [operator handoff](OPERATOR.md). " .. "Use the [backlog](BACKLOG.md), [feature map](FEATURES.md) and [acceptance ledger](ACCEPTANCE.md).\n" .. "See the [product kit](" .. base .. "docs/api.md#product-kit) for setup.\n"
		elseif name == "OPERATOR" then
			text = text:gsub("%[command%]", seat)
		end
		add(name .. ".md", text)
	end
	local function template(path: string): string
		return (read("templates/product/" .. path):gsub("<rev>", rev):gsub("<verify>", verify))
	end
	for _, path in
		{
			"OWNER.md",
			"stylua.toml",
			"lint.config.luau",
			"tools/check.luau",
			"tools/burndown.luau",
			"tools/lanes.luau",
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
	add(".gitignore", ".lpm/\n.lute/\n.ops/\n")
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
