--!strict
local Bdd = require("@verify/src/bdd")
local ConfigSource = require("../extensions/luau/config-source")
local Files = require("./lib/ops-files")
local PinLinks = require("../extensions/luau/pin-links")
local Runner = require("./lib/check-runner")
local Temporary = require("@verify/src/checks").temporaryDirectory
local UnitReuse = require("../extensions/luau/unit-reuse")
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local process = require("@std/process")

local LOCK = 'return { dependencies = { ui = "ui@v1" }, packages = { ["ui@v1"] = { rev = "v1" } } }'

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.it("reuses a check while its own inputs are unchanged, across commits of a real repository", function()
		Temporary.run(Temporary.root(), "content-keys", function(directory)
			local root = if directory:sub(1, 1) == "/" then directory else tostring(process.cwd()) .. "/" .. directory
			local repo = root .. "/repo"
			local function git(...: string)
				local result = process.run({ "git", "-C", repo, ... })
				assert(result.ok, result.stderr)
			end
			local function write(path: string, text: string)
				fs.createDirectory(assert((repo .. "/" .. path):match("^(.+)/[^/]+$")), { makeParents = true })
				fs.writeStringToFile(repo .. "/" .. path, text)
			end
			fs.createDirectory(repo)
			git("init", "--quiet", "--initial-branch=main")
			git("config", "user.name", "Test")
			git("config", "user.email", "test@example.com")
			git("config", "core.hooksPath", "/dev/null")
			write(".gitignore", "build\n")
			write("pkg.lock.luau", LOCK)
			write("score.verify.luau", 'require("./score")\nrequire("./build/ids")')
			write("score.luau", "return 1")
			write("menu.verify.luau", 'require("@ui/Button")\nlocal text = read("docs/menu.md")')
			write("docs/menu.md", "menu")
			write("loader.verify.luau", "require(target)")
			write("build/ids.luau", "return 1")

			local cache = Runner.host(root .. "/passes", "runtime", process.run)
			cache.keys = function(cwd, tree, names)
				local function read(path: string): string?
					return Files.readFile(cwd .. "/" .. path)
				end
				local run = cache.git(cwd)
				local source = PinLinks.source(ConfigSource.new(read), read("pkg.lock.luau") or "")
				local rows: { UnitReuse.Row } = {}
				for _, name in names do
					table.insert(rows, { unit = name, entries = { name } })
				end
				return UnitReuse.keys(rows, {
					tree = UnitReuse.tree(source, function(path)
						local full = cwd .. "/" .. path
						return if fs.exists(full) then fs.type(full) else nil
					end, assert(UnitReuse.tracked(run))),
					git = run,
					revision = tree,
					hash = UnitReuse.hash(run, source.read, {}, 4096),
					digest = Files.sha256,
				})
			end
			local checks = { "score.verify.luau", "menu.verify.luau", "loader.verify.luau" }
			local function commit()
				git("add", ".")
				git("commit", "--quiet", "--allow-empty", "-m", "change")
			end
			local function pending(): { string }
				local plan = Runner.plan(cache, repo, checks)
				plan.passed(plan.pending)
				return plan.pending
			end
			local score, menu, loader = checks[1], checks[2], checks[3]
			commit()
			expect(pending()):toEqual(checks)
			expect(pending()):toEqual({})
			write("README.md", "unrelated")
			commit()
			expect(pending()):toEqual({})
			write("score.luau", "return 2")
			commit()
			expect(pending()):toEqual({ score, loader })
			write("docs/menu.md", "changed")
			commit()
			expect(pending()):toEqual({ menu })
			write("pkg.lock.luau", (LOCK:gsub('rev = "v1"', 'rev = "v2"')))
			commit()
			expect(pending()):toEqual({ menu, loader })
			write("build/ids.luau", "return 2")
			expect(pending()):toEqual({ score })
			write("score.luau", "return 1")
			write("build/ids.luau", "return 1")
			commit()
			expect(pending()):toEqual({ loader })

			write("score.luau", "return 3")
			commit()
			local plan = Runner.plan(cache, repo, { score })
			write("build/ids.luau", "return 4")
			plan.passed({ score })
			write("build/ids.luau", "return 1")
			expect(pending()):toEqual({ score, loader })
			write("score.luau", "return 4")
			expect(Runner.plan(cache, repo, checks).pending):toEqual(checks)
			return true
		end)
	end)
end
