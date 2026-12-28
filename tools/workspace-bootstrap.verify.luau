--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Bootstrap = require("./lib/workspace-bootstrap")
local Setup = require("../extensions/luau/worker-setup")

type Fixture = { commands: { string }, lines: { string }, paths: { [string]: boolean }, code: number }

local function run(fixture: Fixture, options: Bootstrap.Options, after: { Setup.Step }?): number
	return Bootstrap.run(options, {
		repo = "/repo",
		branchPrefix = "work/",
		config = function(base)
			return { base = base, directories = { "build" }, inputs = {} }
		end,
		after = after or {},
		command = function(selected)
			return { "setup", if selected.check then "--check" else "--prepare" }
		end,
	}, {
		setup = {
			run = function(command, cwd)
				table.insert(fixture.commands, (cwd or ".") .. "$ " .. table.concat(command, " "))
				local code = if command[1] == "setup" then fixture.code else 0
				local missing = command[2] == "rev-parse" and command[4] == "--quiet"
				return { exitcode = if missing then 1 else code, stdout = "0", stderr = "" }
			end,
			exists = function(path)
				return fixture.paths[path] == true
			end,
			modified = function()
				return nil
			end,
			read = function()
				return nil
			end,
			write = function() end,
			remove = function() end,
			createDirectory = function(path)
				fixture.paths[path] = true
			end,
		},
		log = function(line)
			table.insert(fixture.lines, line)
		end,
	})
end

local function fixture(code: number?): Fixture
	return { commands = {}, lines = {}, paths = {}, code = code or 0 }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("workspace bootstrap", function()
		it("parses one path and its options and refuses anything else", function()
			local parsed = Bootstrap.parse({ "../lane", "--branch=fix", "--base=next", "--check" }, "main")
			expect(parsed):toEqual({ path = "../lane", branch = "fix", base = "next", check = true })
			expect(Bootstrap.parse({}, "main")):toEqual({ base = "main", check = false })
			for _, arguments in { { "--unknown" }, { "a", "b" }, { "" }, { "--branch=fix" } } do
				local options, problem = Bootstrap.parse(arguments, "main")
				expect(options):toBe(nil)
				expect(problem ~= nil):toBe(true)
			end
		end)

		it("creates a named worktree, prepares it there and returns its exit code", function()
			local state = fixture(3)
			expect(run(state, { path = "../trees/door", base = "main", check = false })):toBe(3)
			local created = "/repo$ git worktree add -b work/door /repo/../trees/door main"
			expect(table.find(state.commands, created) ~= nil):toBe(true)
			expect(state.commands[#state.commands]):toBe("/repo/../trees/door$ setup --prepare")
		end)

		it("prepares the current checkout and fails when a later step fails", function()
			local state = fixture()
			expect(run(state, { base = "main", check = false })):toBe(0)
			expect(state.paths.build):toBe(true)
			expect(state.lines[#state.lines]):toBe("workspace is ready")
			local broken: Setup.Step = {
				name = "types",
				run = function(name)
					return { name = name, status = "FAIL", detail = "offline" }
				end,
			}
			expect(run(state, { base = "main", check = false }, { broken })):toBe(1)
			expect(state.lines[#state.lines]):toBe("workspace is not ready: 1 failed steps")
		end)

		it("checks the current checkout without preparing it", function()
			local state = fixture()
			expect(run(state, { base = "main", check = true })):toBe(0)
			expect(state.paths.build):toBe(nil)
			expect(state.lines):toEqual({ "workspace is current" })
		end)
	end)
end
