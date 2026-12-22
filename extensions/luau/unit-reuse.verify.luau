--!strict

local Impacted = require("./impacted-groups")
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
		end
		return false, ""
	end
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
			local text = [[x("./docs/A.md" .. 'src/ui/' .. `/docs/B.md` .. "../up" .. "a b" .. "." .. "x//y" .. "src")]]
			test.expect(UnitReuse.literals(text)):toEqual({ "docs/A.md", "src", "src/ui", "docs/B.md" })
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

		test.it("depends on the unit, its requires, named repository paths and vendored pins", function()
			local tree = UnitReuse.tree(source(files), kinds(known), tracked, vendored)
			local dependencies = UnitReuse.dependencies({ unit, spec }, tree)
			local directories = table.clone(dependencies.directories)
			table.sort(directories)
			test.expect(directories):toEqual({ "docs/samples", "src" })
			test.expect(dependencies.generated):toEqual({ "src/generated-ids.luau" })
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
			test.expect(plain.generated):toEqual({ "src/generated-ids.luau", "vendor/lib/core.luau" })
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
			test.expect(generated.stamps[1]):toBe("runtime-1\nf00d a.luau")
			test.expect(generated.causes[1]):toBe(UnitReuse.STALE)
			UnitReuse.record(records, "ui", "01-a.check", "aaa111", "runtime-1\nf00d a.luau", 1000)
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

		test.it("fingerprints small generated files without checkout ids and large ones by blob", function()
			local generated = {
				["build/identity.luau"] = 'return { commit = "beef01", tree = "cafe02" }',
				["build/large.luau"] = string.rep("x", 65),
			}
			local asked: { string } = {}
			local hash = UnitReuse.hash(function(args: { string }): (boolean, string)
				table.move(args, 1, #args, 1, asked)
				return args[1] == "hash-object", "d00d\n"
			end, function(path: string): string?
				return generated[path]
			end, { "beef01", "cafe02" }, 64)
			local hashes = hash({ "build/identity.luau", "build/large.luau", "build/gone.luau" })
			test.expect(hashes["build/identity.luau"])
				:toBe('text return { commit = "<checkout>", tree = "<checkout>" }')
			test.expect(hashes["build/large.luau"]):toBe("d00d")
			test.expect(hashes["build/gone.luau"]):toBeNil()
			test.expect(asked):toEqual({ "hash-object", "--", "build/large.luau", "build/gone.luau" })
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
