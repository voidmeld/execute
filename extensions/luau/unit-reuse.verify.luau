--!strict

local Impacted = require("./impacted-groups")
local SourceText = require("./source-text")
local UnitReuse = require("./unit-reuse")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

local function memory(clock: { now: number }): UnitReuse.Store
	local files: { [string]: string } = {}
	local times: { [string]: number } = {}
	return {
		read = function(path: string): string?
			return files[path]
		end,
		write = function(path: string, text: string)
			files[path] = text
			times[path] = clock.now
		end,
		list = function(directory: string): { { name: string, directory: boolean, modified: number } }
			local listed = {}
			for path, modified in times do
				local name = path:sub(#directory + 2)
				if path:sub(1, #directory + 1) == directory .. "/" and not name:find("/", 1, true) then
					table.insert(listed, { name = name, directory = false, modified = modified })
				end
			end
			return listed
		end,
		remove = function(path: string)
			files[path] = nil
			times[path] = nil
		end,
	}
end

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

type Checkout = {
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
	[spec] = table.concat({
		'local Ui = require("@src/ui")',
		'local guide = read("docs/GUIDE.md")',
		'local root = "src"',
	}, "\n"),
	["src/ui.luau"] = table.concat({
		'local Core = require("@lib/core")',
		'local Ids = require("./generated-ids")',
		'local log = ".cache/stats.log"',
		'return list("./docs/samples/")',
	}, "\n"),
	["src/generated-ids.luau"] = 'return "docs/STATE.md"',
	["vendor/lib/core.luau"] = 'return "docs/NOTES.md"',
}
local known = {
	["docs/GUIDE.md"] = "file",
	["docs/STATE.md"] = "file",
	["docs/NOTES.md"] = "file",
	["docs/samples"] = "dir",
	[".cache/stats.log"] = "file",
	["src"] = "dir",
}
local vendored: UnitReuse.Vendored = { prefix = "vendor/", pins = { "deps.lock" } }
local tracked = set({ unit, spec, "src/ui.luau", "docs/GUIDE.md", "docs/STATE.md", "deps.lock" })

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	test.describe("unit reuse", function()
		test.it("keys a clean top-level checkout by its commit and refuses dirty, fresh and nested runs", function()
			test.expect(UnitReuse.commit(git("", "", {}), false, "/bin/runtime")):toBe("beef01")
			test.expect(UnitReuse.commit(git(" M docs/STATE.md\n", "", {}), false, "/bin/runtime")):toBeNil()
			test.expect(UnitReuse.commit(git("", "", {}), true, "/bin/runtime")):toBeNil()
			test.expect(UnitReuse.commit(git("", "src/", {}), false, "/bin/runtime")):toBeNil()
			test.expect(UnitReuse.commit(git("", "", {}), false, nil)):toBeNil()
			test.expect(UnitReuse.commit(git("", "", {}), false, "")):toBeNil()
		end)

		test.it("reads repository paths from quoted literals and probes only listed top-level names", function()
			local text = [[x("./docs/A.md", 'src/ui/', `/docs/B.md`, "../up", "a b", ".", "x//y", "src", "src")]]
			test.expect(UnitReuse.literals(text)):toEqual({ "docs/A.md", "src/ui", "docs/B.md", "a b", "x/y", "src" })
			local probes = 0
			local kind = UnitReuse.kind({ "docs" }, function(path: string): string?
				probes += 1
				return if path == "docs/A.md" then "file" else nil
			end)
			test.expect(kind("docs/A.md")):toBe("file")
			test.expect(kind("docs/A.md")):toBe("file")
			test.expect(kind("docs/gone.md")):toBeNil()
			test.expect(kind("docs/gone.md")):toBeNil()
			test.expect(kind("elsewhere/A.md")):toBeNil()
			test.expect(probes):toBe(2)
		end)

		test.it("skips required names and marks the joined ends of concatenated text", function()
			local scan = SourceText.scan(table.concat({
				'local a = require "x/a"',
				'local b = require("x/b")',
				'local c = require ("x/c") .. "x/d"',
				'path ..= "docs/e"',
				'f(..., "docs/f")',
				'local g = "a/%s/b" .. "c/$name"',
				'local h = prefix .. "docs/h"',
			}, "\n"))
			local hole = SourceText.HOLE
			test.expect(scan.literals):toEqual({ "x/d", "docs/e", "docs/f", "a/%s/bc/$name", "docs/h" })
			test.expect(scan.texts):toEqual({
				hole .. "x/d",
				hole .. "docs/e",
				"docs/f",
				"a/" .. hole .. "/bc/" .. hole,
				hole .. "docs/h",
			})
		end)

		test.it("follows imports even when a parent names the imported file as data first", function()
			local entry = "src/entry.luau"
			local inner = "src/inner.luau"
			local leaf = "src/leaf.luau"
			local modules = {
				[entry] = 'local path = "src/inner.luau"\nreturn require("./outer")',
				["src/outer.luau"] = 'return require("./inner")',
				[inner] = 'return require("./leaf")',
				[leaf] = "return 1",
			}
			local tree =
				UnitReuse.tree(source(modules), kinds({ [inner] = "file" }), { [entry] = true, [inner] = true })
			local dependencies = UnitReuse.dependencies({ entry }, tree)
			test.expect(UnitReuse.cause({ leaf }, dependencies)):toBe(leaf)
			test.expect(UnitReuse.cause({ "src/unrelated.luau" }, dependencies)):toBeNil()
		end)

		test.it("runs a unit again when a path that it names changes, however the text around it is quoted", function()
			local texts: { [string]: string } = {
				['read("docs/a.md")'] = "docs/a.md",
				["read('./docs/a.md')"] = "docs/a.md",
				['f("it\'s", \'say "x"\', "docs/a.md")'] = "docs/a.md",
				["read([[docs/a.md]])"] = "docs/a.md",
				['show(`{read("docs/a.md")}`)'] = "docs/a.md",
				['show(`{f("{")}`); read("docs/a.md")'] = "docs/a.md",
				["show(`{f('}')} \\{`); read('docs/a.md')"] = "docs/a.md",
				['show(`{f({ g(`{"{"}`) })}`); read("docs/a.md")'] = "docs/a.md",
				['read("docs/\\97.md")'] = "docs/a.md",
				['read("docs/\\x61.md")'] = "docs/a.md",
				['read("docs/\\u{61}.md")'] = "docs/a.md",
				['require("./b"); read("art/icon@2x.txt")'] = "art/icon@2x.txt",
				['read("docs/caf\xc3\xa9 menu.md")'] = "docs/caf\xc3\xa9 menu.md",
				['if path == "docs/a.md" then read(path) end'] = "docs/a.md",
			}
			for text, path in texts do
				local at: Checkout = { files = { ["a.verify.luau"] = text, [path] = "", ["docs/other.md"] = "" } }
				expect(rerun(at)):toBeNil()
				expect(rerun(at, path)):toBe(path)
				expect(rerun(at, "docs/other.md")):toBeNil()
			end
			local commented: Checkout = { files = { ["a.verify.luau"] = '-- "docs/a.md"', ["docs/a.md"] = "" } }
			expect(rerun(commented, "docs/a.md")):toBeNil()
		end)

		test.it("runs a unit again for every path that a name built behind a literal directory can mean", function()
			for _, text in
				{
					'read("docs/" .. name)',
					'read("docs/" .. name .. ".md")',
					'read("docs" .. "/" .. name)',
					'read(root .. "/docs/" .. name)',
					"read(`docs/{name}.md`)",
					'read(("%s/docs/%s.md"):format(root, name))',
				}
			do
				local at: Checkout = {
					files = { ["a.verify.luau"] = 'require("./helper")', ["helper.luau"] = text, ["docs/a.md"] = "" },
				}
				expect(rerun(at, "docs/a.md")):toBe("docs/a.md")
				expect(rerun(at, "docs/new.md")):toBe("docs/new.md")
				expect(rerun(at, "notes/a.md")):toBeNil()
			end
		end)

		test.it("finds each path inside a longer string", function()
			local texts = {
				[[run({ "sh", "-c", "cat docs/a.md && true" })]],
				[[run({ "tool", "--config=docs/a.md" })]],
				[[run({ "tool", "--config", "docs/a.md:12" })]],
				[[say("See docs/a.md.")]],
				[[run("cat 'docs/a.md' >out")]],
				[[run("cat $ROOT/docs/a.md ${ROOT}/x")]],
				[[run("cat docs/" .. name)]],
				[[run(("cat %s/docs/%s.md"):format(root, name))]],
				[[run("cat docs/$name.md")]],
				[[run("ls docs/")]],
				[[list("docs/")]],
				[[run("curl -d @docs/a.md")]],
				[[run("cat ${ROOT}/docs/a.md")]],
				[[glob(root .. "/docs/*.md")]],
				[[run("docs/b.md" .. separator .. "docs/a.md")]],
				[[show(`{f("{")}`); read(`docs/{name}.md`)]],
				[[glob("docs/*.md")]],
				[[glob("docs/a*.md")]],
				[[glob("docs/**/a.md")]],
				[[text:match("docs/%w+%.md")]],
				[[text:match("^docs/[^/]+%.md$")]],
				"list([[\ndocs/b.md\ndocs/a.md\n]])",
				'list("docs/b.md\\ndocs/a.md\\n")',
			}
			for _, text in texts do
				local at: Checkout = {
					files = { ["a.verify.luau"] = 'require("./helper")', ["helper.luau"] = text, ["docs/a.md"] = "" },
				}
				expect(rerun(at, "docs/a.md") or text):toBe("docs/a.md")
				expect(rerun(at, "notes/b.md")):toBeNil()
			end
			local spaced: Checkout = {
				files = {
					["a.verify.luau"] = "list([[\n  docs/my menu.md\n  Makefile.am\n]])",
					["docs/my menu.md"] = "",
				},
			}
			expect(rerun(spaced, "docs/my menu.md")):toBe("docs/my menu.md")
			expect(rerun(spaced, "Makefile.am")):toBe("Makefile.am")
			local prose: Checkout = {
				files = {
					["a.verify.luau"] = 'say("<docs>the docs and Makefile</docs>")',
					["docs/a.md"] = "",
					Makefile = "",
				},
			}
			expect(rerun(prose, "docs/a.md")):toBeNil()
			expect(rerun(prose, "Makefile")):toBe("Makefile")
		end)

		test.it("runs a unit again for every file that the literal parts of a name can match", function()
			for _, text in
				{
					'read(("notes-%s.md"):format(name))',
					'read("notes-" .. name .. ".md")',
					'read("notes-" .. tostring(index) .. ".md")',
					"read(`notes-{name}.md`)",
					'read(root .. "/notes-" .. name)',
					'read(name .. "-a.md")',
				}
			do
				local at: Checkout = { files = { ["a.verify.luau"] = text, ["notes-a.md"] = "" } }
				expect(rerun(at, "notes-a.md") or text):toBe("notes-a.md")
				expect(rerun(at, "other.md")):toBeNil()
			end
			for _, text in { 'read(name .. ".md")', 'read(root .. "/" .. name .. ".md")', 'say("notes-" .. name)' } do
				expect(rerun({ files = { ["a.verify.luau"] = text, ["notes-a.md"] = "" } }, "notes-a.md")):toBeNil()
			end
		end)

		test.it("runs a unit again when an alias that it requires through moves", function()
			local files = {
				["a.verify.luau"] = 'require("@Shared/x")',
				["old/x.luau"] = "",
				["new/x.luau"] = "",
				[".config.luau"] = "",
			}
			local before: Checkout = { files = files, aliases = { shared = "old" } }
			local added: Checkout = { files = files, aliases = { shared = "old", Other = "new" } }
			local moved: Checkout = { files = files, aliases = { shared = "new" } }
			expect(rerun(before, ".config.luau", added)):toBeNil()
			expect(rerun(before, ".config.luau", moved)):toBe(UnitReuse.STALE)
			expect(rerun(before, "old/x.luau")):toBe("old/x.luau")
			local unresolved: Checkout = { files = files }
			expect(rerun(unresolved, ".config.luau", moved)):toBe(UnitReuse.STALE)
		end)

		test.it("finds a path that a caller hands to a helper that joins it to the root", function()
			local at: Checkout = {
				files = {
					["a.verify.luau"] = 'local Read = require("./helper")\nRead("docs/a.md")',
					["helper.luau"] = 'return function(path) return read(root .. "/" .. path) end',
					["docs/a.md"] = "",
					["docs/b.md"] = "",
				},
			}
			expect(rerun(at, "docs/a.md")):toBe("docs/a.md")
			expect(rerun(at, "docs/b.md")):toBeNil()
		end)

		test.it("runs a unit again when a directory that it lists gains, changes or loses a file", function()
			local at: Checkout = {
				files = {
					["a.verify.luau"] = 'require("./helper")\nlist("docs")',
					["helper.luau"] = 'list("art/icons")\nread("art/gone.png")',
					["docs/a.md"] = "",
					["art/icons/a.png"] = "",
					["art/b.png"] = "",
				},
			}
			for _, path in { "docs/a.md", "docs/new/b.md", "art/icons/new.png", "art/gone.png" } do
				expect(rerun(at, path)):toBe(path)
			end
			expect(rerun(at, "art/b.png")):toBeNil()
			expect(rerun(at, "docs-old/a.md")):toBeNil()
		end)

		test.it("ignores a single word outside an entry, and resolves a path from the file's own folder", function()
			local at: Checkout = {
				files = {
					["a.verify.luau"] = 'require("./src/ui/helper")',
					["src/ui/helper.luau"] = 'local kind = "docs"\nread("fixtures/a.json")\nread("../data/b.json")',
					["docs/a.md"] = "",
					["src/ui/fixtures/a.json"] = "",
					["src/data/b.json"] = "",
				},
			}
			expect(rerun(at, "docs/a.md")):toBeNil()
			expect(rerun(at, "src/ui/fixtures/a.json")):toBe("src/ui/fixtures/a.json")
			expect(rerun(at, "src/data/b.json")):toBe("src/data/b.json")
		end)

		test.it("fingerprints the untracked and ignored files that a unit names or reaches", function()
			local tracked = {
				["a.verify.luau"] = 'local ids = require("./ids")\nlist("build/out")\nread(".cache/a.txt")',
				["build/out/kept.txt"] = "",
			}
			local base: { [string]: string } = {
				["ids.luau"] = 'return read("docs/a.md")',
				["build/out/a.log"] = "one",
				[".cache/a.txt"] = "one",
				["other.log"] = "one",
			}
			local before: Checkout = { files = tracked, others = base }
			expect(rerun(before)):toBeNil()
			expect(rerun(before, "docs/a.md")):toBe("docs/a.md")
			local expected: { [string]: boolean } = {
				["ids.luau"] = true,
				["build/out/a.log"] = true,
				["build/out/new.log"] = true,
				[".cache/a.txt"] = true,
				["other.log"] = false,
			}
			for path, stale in expected do
				local others = table.clone(base)
				others[path] = "two"
				expect(rerun(before, nil, { files = tracked, others = others })):toBe(
					if stale then UnitReuse.STALE else nil
				)
			end
		end)

		test.it("misses a path that arrives as data until an entry names it", function()
			local files = {
				["a.verify.luau"] = 'for _, path in decode(read("data/list.json")) do read(root .. "/" .. path) end',
				["data/list.json"] = '["docs/a.md"]',
				["docs/a.md"] = "",
			}
			expect(rerun({ files = files }, "data/list.json")):toBe("data/list.json")
			expect(rerun({ files = files }, "docs/a.md")):toBeNil()
			expect(rerun({ files = files, entries = { "a.verify.luau", "docs/a.md" } }, "docs/a.md")):toBe("docs/a.md")
			local loader = { ["a.verify.luau"] = "require(process.env.MODULE)", ["b.luau"] = "" }
			expect(rerun({ files = loader }, "b.luau")):toBeNil()
			for _, root in { ".", "./", "*.md" } do
				local lister = { ["a.verify.luau"] = ('list("%s")'):format(root), ["b.md"] = "" }
				expect(rerun({ files = lister }, "b.md")):toBeNil()
			end
			local command = {
				["a.verify.luau"] = 'run("lute run tools/check.luau")',
				["tools/check.luau"] = 'require("./lib")',
				["tools/lib.luau"] = "",
			}
			expect(rerun({ files = command }, "tools/check.luau")):toBe("tools/check.luau")
			expect(rerun({ files = command }, "tools/lib.luau")):toBeNil()
			local entries = { "a.verify.luau", "tools/check.luau" }
			expect(rerun({ files = command, entries = entries }, "tools/lib.luau")):toBe("tools/lib.luau")
		end)

		test.it("follows links, and runs a unit again when the links themselves change", function()
			local files = { ["a.verify.luau"] = "", ["place.json"] = "", ["src/a.luau"] = "", ["src/b.luau"] = "" }
			local function linked(targets: { string }): Checkout
				return {
					files = files,
					links = function(path: string): { string }
						return if path == "a.verify.luau" then targets else {}
					end,
				}
			end
			expect(rerun(linked({ "src/a.luau" }), "src/a.luau")):toBe("src/a.luau")
			expect(rerun(linked({ "src/" }), "src/new.luau")):toBe("src/new.luau")
			expect(rerun(linked({ "src/a.luau" }), "src/b.luau")):toBeNil()
			expect(rerun(linked({ "src/a.luau", "src/b.luau" }), "src/b.luau", linked({ "src/a.luau" }))):toBe(
				UnitReuse.STALE
			)
		end)

		test.it("always runs a unit whose inputs it cannot know", function()
			expect(rerun({ files = { ["a.verify.luau"] = "" }, entries = {} })):toBe("no entries")
			expect(rerun({ files = { ["a.verify.luau"] = "" }, entries = { "ui" } })):toBe("ui is not a file")
			expect(rerun({ files = { ["a.verify.luau"] = "" }, unlisted = true })):toBe(
				"untracked files that Git cannot list"
			)
		end)

		test.it("depends on the unit, its requires, named repository paths and vendored pins", function()
			local tree = UnitReuse.tree(source(files), kinds(known), tracked, vendored)
			local dependencies = UnitReuse.dependencies({ unit, spec }, tree)
			local directories = table.clone(dependencies.directories)
			table.sort(directories)
			test.expect(directories):toEqual({ "docs/samples", "src" })
			test.expect(dependencies.generated):toEqual({ ".cache/stats.log", "src/generated-ids.luau" })
			for _, path in { unit, spec, "src/ui.luau", "docs/GUIDE.md", ".cache/stats.log", "deps.lock" } do
				test.expect(dependencies.paths[path]):toBe(true)
			end
			test.expect(dependencies.paths["docs/STATE.md"]):toBeNil()
			test.expect(dependencies.paths["docs/NOTES.md"]):toBeNil()
			test.expect(UnitReuse.cause({ "docs/NOTES.md", "docs/GUIDE.md" }, dependencies)):toBe("docs/GUIDE.md")
			test.expect(UnitReuse.cause({ "docs/samples/one.md" }, dependencies)):toBe("docs/samples/one.md")
			test.expect(UnitReuse.cause({ "deps.lock" }, dependencies)):toBe("deps.lock")
			test.expect(UnitReuse.cause({ "src/other.luau" }, dependencies)):toBe("src/other.luau")
			test.expect(UnitReuse.cause({ "docs/STATE.md", "docs/samples.md", "other/a.luau" }, dependencies)):toBeNil()
			local plain = UnitReuse.dependencies({ unit, spec }, UnitReuse.tree(source(files), kinds(known), tracked))
			test.expect(plain.paths["deps.lock"]):toBeNil()
			test.expect(plain.generated)
				:toEqual({ ".cache/stats.log", "src/generated-ids.luau", "vendor/lib/core.luau" })
		end)

		test.it("skips unchanged units for the same runtime and generated files and keeps fixtures whole", function()
			local clock = { now = 1000 }
			local records: UnitReuse.Records = { store = memory(clock), root = "/reuse", keep = 4, keepSeconds = 3600 }
			local sources: { [string]: string } = {}
			local rows: { UnitReuse.Row } = {}
			local paths: { string } = {}
			for index, name in { "a", "b", "c", "d", "e" } do
				sources[name .. ".verify.luau"] = ('require("./%s")'):format(name)
				sources[name .. ".luau"] = "return true"
				local file = ("%02d-%s.check"):format(index, name)
				table.insert(paths, "checks/" .. file)
				table.insert(paths, name .. ".verify.luau")
				table.insert(paths, name .. ".luau")
				table.insert(rows, {
					unit = file,
					entries = { "checks/" .. file, name .. ".verify.luau" },
					fixture = if name == "c" or name == "d" then "shared" else nil,
				})
				UnitReuse.record(records, "ui", file, "aaa111", if name == "e" then "runtime-2" else "runtime-1", 1000)
			end
			local function plan(
				diffs: { [string]: string },
				hashes: { [string]: string }?,
				untracked: string?
			): UnitReuse.Plan
				local present = set(paths)
				if untracked then
					present[untracked] = nil
				end
				return UnitReuse.plan({
					records = records,
					group = "ui",
					runtime = "runtime-1",
					commit = "beef01",
					rows = rows,
					tree = UnitReuse.tree(source(sources), kinds({}), present),
					git = git("", "", diffs),
					hash = function(): { [string]: string }
						return hashes or {}
					end,
				})
			end
			local unrelated = plan({ aaa111 = "docs/STATE.md\n" })
			test.expect(unrelated.skips):toEqual({ "aaa111", "aaa111", "aaa111", "aaa111" })
			test.expect(unrelated.causes):toEqual({ [5] = UnitReuse.STALE })
			local touched = plan({ aaa111 = "b.luau\nc.verify.luau\n" })
			test.expect(touched.skips):toEqual({ "aaa111" })
			test.expect(touched.causes):toEqual({
				[2] = "b.luau",
				[3] = "c.verify.luau",
				[4] = "fixture shared",
				[5] = UnitReuse.STALE,
			})
			test.expect(plan({}).skips):toEqual({})
			local generated = plan({ aaa111 = "" }, { ["a.luau"] = "f00d" }, "a.luau")
			local stamp = assert(generated.stamps[1])
			test.expect(stamp:match("^runtime%-1\n%x+$")):toBe(stamp)
			test.expect(generated.causes[1]):toBe(UnitReuse.STALE)
			UnitReuse.record(records, "ui", "01-a.check", "aaa111", stamp, 1000)
			test.expect(plan({ aaa111 = "" }, { ["a.luau"] = "f00d" }, "a.luau").skips[1]):toBe("aaa111")
			test.expect(plan({ aaa111 = "" }, { ["a.luau"] = "cafe" }, "a.luau").skips[1]):toBeNil()
			test.expect(plan({ aaa111 = "" }, {}, "a.luau").stamps[1]):toBeNil()
		end)

		test.it("never reuses a pass that an earlier release recorded", function()
			local clock = { now = 1000 }
			local records: UnitReuse.Records = { store = memory(clock), root = "/reuse", keep = 4, keepSeconds = 3600 }
			local function plan(): UnitReuse.Plan
				return UnitReuse.plan({
					records = records,
					group = "ui",
					runtime = "runtime-1",
					commit = "beef01",
					rows = { { unit = "01-a.check", entries = { "a.verify.luau" } } },
					tree = UnitReuse.tree(
						source({ ["a.verify.luau"] = "return true" }),
						kinds({}),
						set({ "a.verify.luau" })
					),
					git = git("", "", { aaa111 = "" }),
					hash = function(): { [string]: string }
						return {}
					end,
				})
			end
			local stamp = assert(plan().stamps[1])
			records.store.write("/reuse/ui/01-a.check/aaa111", stamp)
			test.expect(plan().skips):toEqual({})
			test.expect(plan().causes):toEqual({ UnitReuse.STALE })
			UnitReuse.record(records, "ui", "01-a.check", "aaa111", stamp, clock.now)
			test.expect(plan().skips):toEqual({ "aaa111" })
		end)

		test.it("fingerprints generated files without checkout ids, and a file it cannot read by blob", function()
			local generated = {
				["build/identity.luau"] = 'return { commit = "beef01", tree = "cafe02" }',
				["build/large.luau"] = "beef01" .. string.rep("x", 65),
				["build/other.luau"] = "cafe02" .. string.rep("x", 65),
			}
			local asked: { string } = {}
			local hash = UnitReuse.hash(function(args: { string }): (boolean, string)
				table.move(args, 1, #args, 1, asked)
				return args[1] == "hash-object", "d00d\n"
			end, function(path: string): string?
				return generated[path]
			end, { "beef01", "cafe02" }, 64)
			local hashes = hash({ "build/identity.luau", "build/large.luau", "build/other.luau", "build/image.png" })
			test.expect(hashes["build/identity.luau"])
				:toBe('text return { commit = "<checkout>", tree = "<checkout>" }')
			test.expect(hashes["build/large.luau"]:match("^sha256 %x+$")):toBeTruthy()
			test.expect(hashes["build/large.luau"]):toBe(hashes["build/other.luau"])
			test.expect(hashes["build/image.png"]):toBe("d00d")
			test.expect(asked):toEqual({ "hash-object", "--", "build/image.png" })
		end)

		test.it("keeps the newest records of a unit and drops records past the keep window", function()
			local clock = { now = 1000 }
			local records: UnitReuse.Records = { store = memory(clock), root = "/reuse", keep = 4, keepSeconds = 3600 }
			for index = 1, 6 do
				clock.now = 1000 + index
				UnitReuse.record(records, "ui", "01-a.check", ("c%d"):format(index), "runtime-1", clock.now)
			end
			local kept = UnitReuse.recorded(records, "ui", "01-a.check", "runtime-1")
			test.expect(#kept):toBe(4)
			test.expect(kept[1]):toBe("c6")
			clock.now = 1000 + 3 * 3600
			UnitReuse.record(records, "ui", "01-a.check", "fff999", "runtime-1", clock.now)
			test.expect(UnitReuse.recorded(records, "ui", "01-a.check", "runtime-1")):toEqual({ "fff999" })
			test.expect(pcall(UnitReuse.record, records, "ui", "..", "fff999", "runtime-1", clock.now)):toBe(false)
		end)
	end)
end
