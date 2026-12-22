--!strict

local Bdd = require("@verify/src/bdd")
local ConfigSource = require("../extensions/luau/config-source")
local Runner = require("./lib/check-runner")
local Temporary = require("@verify/src/checks").temporaryDirectory
local UnitReuse = require("../extensions/luau/unit-reuse")
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local process = require("@std/process")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.it("reuses a unit across real commits until one of its inputs changes", function()
		Temporary.run(Temporary.root(), "unit-reuse", function(root)
			local cache = Runner.host(root .. "/.git/passes", "runtime", process.run)
			local git = cache.git(root)
			local records: UnitReuse.Records =
				{ store = cache.records.store, root = root .. "/.git/units", keep = 4, keepSeconds = 3600 }
			local function run(...: string)
				local passed, output = git({ ... })
				assert(passed, table.concat({ ... }, " ") .. output)
			end
			local function write(path: string, text: string)
				local parent = path:match("^(.+)/[^/]*$")
				if parent then
					fs.createDirectory(root .. "/" .. parent, { makeParents = true })
				end
				fs.writeStringToFile(root .. "/" .. path, text)
			end
			local function read(path: string): string?
				local full = root .. "/" .. path
				return if fs.exists(full) and fs.type(full) == "file" then fs.readFileToString(full) else nil
			end
			local function plan(): (UnitReuse.Plan, string)
				local commit = assert(UnitReuse.commit(git, false, "runtime"), "expected a clean checkout")
				local tree = UnitReuse.tree(
					ConfigSource.new(read),
					UnitReuse.kind({ "docs", "build", ".cache", "tool.sh" }, function(path)
						local full = root .. "/" .. path
						return if fs.exists(full) then fs.type(full) else nil
					end),
					assert(UnitReuse.tracked(git))
				)
				local found = UnitReuse.plan({
					records = records,
					group = "group",
					runtime = "runtime",
					commit = commit,
					rows = { { unit = "unit", entries = { "a.verify.luau" } } },
					tree = tree,
					git = git,
					hash = UnitReuse.hash(git, read, { commit }, 64),
				})
				return found, commit
			end
			local function cause(): string?
				local found, commit = plan()
				if found.skips[1] then
					return nil
				end
				UnitReuse.record(records, "group", "unit", commit, assert(found.stamps[1]), os.time())
				return found.causes[1] or "no record"
			end
			local function commit(path: string, text: string)
				write(path, text)
				run("add", "-A")
				run("commit", "--quiet", "-m", path)
			end
			run("init", "--quiet", "--initial-branch=main")
			run("config", "user.name", "Test")
			run("config", "user.email", "test@example.com")
			run("config", "core.fileMode", "true")
			write(".gitignore", "build/\n.cache/\n")
			write(".config.luau", "return {}\n")
			write("docs/other.md", "one")
			write("tool.sh", "one")
			write("build/out.log", "one")
			write(".cache/seen.log", "one")
			commit("a.verify.luau", 'list("docs/caf\u{e9}/")\nrun("tool.sh")\nlist("build")\nlist(".cache")\n')
			expect(cause()):toBe("no record")
			expect(cause()):toBeNil()
			commit("docs/other.md", "two")
			write(".cache/seen.log", "two")
			expect(cause()):toBeNil()
			commit("docs/caf\u{e9}/a b.md", "one")
			expect(cause()):toBe("docs/caf\u{e9}/a b.md")
			expect(cause()):toBeNil()
			write("build/new.log", "one")
			expect(cause()):toBe(UnitReuse.STALE)
			expect(cause()):toBeNil()
			local executable = process.run({ "test", "-x", root .. "/tool.sh" }).ok
			assert(process.run({ "chmod", if executable then "-x" else "+x", root .. "/tool.sh" }).ok)
			run("commit", "--quiet", "--all", "-m", "mode")
			expect(cause()):toBe("tool.sh")
			expect(cause()):toBeNil()
			return true
		end)
	end)
end
