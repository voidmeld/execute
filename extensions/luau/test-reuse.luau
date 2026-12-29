--!strict
local Impacted = require("./impacted-groups")
local UnitReuse = require("./unit-reuse")
local Fixtures = require("../../tools/test-fixtures")
local memory = Fixtures.memoryStore
local function source(files: { [string]: string }): Impacted.Source
	return {
		read = function(path: string): string?
			return files[path]
		end,
		aliases = { src = "src", lib = "vendor/lib" },
	}
end
local function kinds(known: { [string]: string }): UnitReuse.Kind
	return function(path: string): string?
		return known[path]
	end
end
local function git(status: string, prefix: string, diffs: { [string]: string }): UnitReuse.Git
	return function(args: { string }): (boolean, string)
		if args[1] == "status" then
			return true, status
		elseif args[1] == "rev-parse" and args[2] == "--show-prefix" then
			return true, prefix .. "\n"
		elseif args[1] == "rev-parse" and args[2] == "HEAD" then
			return true, "beef01\n"
		elseif args[1] == "diff" and diffs[args[4]] then
			return true, diffs[args[4]]
		elseif args[1] == "ls-files" then
			return diffs.others ~= "unlisted", diffs.others or ""
		end
		return false, ""
	end
end
export type Checkout = {
	files: { [string]: string },
	entries: { string }?,
	others: { [string]: string }?,
	links: Impacted.Links?,
	unlisted: boolean?,
	aliases: { [string]: string }?,
}
local function rerun(before: Checkout, changed: string?, after: Checkout?): string?
	local clock = { now = 1000 }
	local records: UnitReuse.Records = { store = memory(clock), root = "/reuse", keep = 4, keepSeconds = 3600 }
	local function plan(at: Checkout): UnitReuse.Plan
		local others: { [string]: string } = at.others or {}
		local known: { [string]: string } = {}
		local tracked: { [string]: boolean } = {}
		local listed = ""
		local function add(path: string)
			known[path] = "file"
			local parent = path:match("^(.+)/[^/]*$")
			while parent do
				known[parent] = "dir"
				parent = parent:match("^(.+)/[^/]*$")
			end
		end
		for path in at.files do
			add(path)
			tracked[path] = true
		end
		for path in others do
			add(path)
			listed ..= path .. "\0"
		end
		local function read(path: string): string?
			return at.files[path] or others[path]
		end
		return UnitReuse.plan({
			records = records,
			group = "group",
			runtime = "runtime",
			commit = "beef01",
			rows = { { unit = "unit", entries = at.entries or { "a.verify.luau" } } },
			tree = UnitReuse.tree({ read = read, aliases = at.aliases or {}, links = at.links }, kinds(known), tracked),
			git = git("", "", {
				aaa111 = if changed then changed .. "\0" else "",
				others = if at.unlisted then "unlisted" else listed,
			}),
			hash = UnitReuse.hash(git("", "", {}), read, {}, 64),
		})
	end
	local first = plan(before)
	if not first.stamps[1] then
		return first.causes[1]
	end
	UnitReuse.record(records, "group", "unit", "aaa111", first.stamps[1], clock.now)
	local second = plan(after or before)
	return if second.skips[1] then nil else second.causes[1]
end
local function set(paths: { string }): { [string]: boolean }
	local found: { [string]: boolean } = {}
	for _, path in paths do
		found[path] = true
	end
	return found
end
local unit = "checks/ui/01-buttons.check"
local spec = "src/ui.verify.luau"
local files: { [string]: string } = {
	[spec] = table.concat(
		{ 'local Ui = require("@src/ui")', 'local guide = read("docs/GUIDE.md")', 'local root = "src"' },
		"\n"
	),
	["src/ui.luau"] = table.concat({
		'local Core = require("@lib/core")',
		'local Ids = require("./generated-ids")',
		'local log = ".cache/stats.log"',
		'return list("./docs/samples/")',
	}, "\n"),
	["src/generated-ids.luau"] = 'return "docs/STATE.md"',
	["vendor/lib/core.luau"] = 'return "docs/NOTES.md"',
}
local known: { [string]: string } = {
	["docs/GUIDE.md"] = "file",
	["docs/STATE.md"] = "file",
	["docs/NOTES.md"] = "file",
	["docs/samples"] = "dir",
	[".cache/stats.log"] = "file",
	["src"] = "dir",
}
local vendored: UnitReuse.Vendored = { prefix = "vendor/", pins = { "deps.lock" } }
local tracked = set({ unit, spec, "src/ui.luau", "docs/GUIDE.md", "docs/STATE.md", "deps.lock" })
return {
	memory = memory,
	git = git,
	rerun = rerun,
	set = set,
	source = source,
	kinds = kinds,
	unit = unit,
	spec = spec,
	files = files,
	known = known,
	vendored = vendored,
	tracked = tracked,
}
