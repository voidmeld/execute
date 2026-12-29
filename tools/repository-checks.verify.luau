--!strict
local Temporary = require("@verify/src/checks").temporaryDirectory
local Fixtures = require("./test-fixtures")
local spec = require("./spec")
local fs = require("@std/fs")
local process = require("@std/process")
return spec(function(it, expect)
	local lute = tostring(process.execPath())
	local tools = tostring(process.cwd()) .. "/tools/"
	type Body = (
		write: (path: string, text: string) -> string,
		check: (name: string, ...string) -> (boolean, string),
		refuse: (problem: string, name: string, ...string) -> ()
	) -> ()
	local function project(body: Body)
		Temporary.run(Temporary.root(), "repository-checks", function(repo)
			assert(process.run({ "git", "init", "-q", "-b", "main" }, { cwd = repo }).ok)
			local function check(name: string, ...: string): (boolean, string)
				assert(process.run({ "git", "add", "-A" }, { cwd = repo }).ok)
				local result = process.run({ lute, "run", tools .. name .. ".luau", ... }, { cwd = repo })
				return result.ok, result.stdout .. result.stderr
			end
			body(Fixtures.writer(repo), check, function(problem, name, ...)
				Fixtures.expectContains(tostring(Fixtures.expectErr(check(name, ...))), problem)
			end)
			return true
		end)
	end
	it("checks a consumer's MIT license under its own copyright line", function()
		project(function(write, check, refuse)
			local holder = "Copyright (c) 2031 Example Maintainers"
			local own = fs.readFileToString("LICENSE")
			local text = own:gsub("Copyright %(c%) [^\n]+", holder, 1)
			local license = write("LICENSE", text)
			expect((check("check-license", "--holder=" .. holder))):toBe(true)
			refuse("must be the exact MIT license text under the line", "check-license")
			write("NOTICE", text)
			fs.remove(license)
			refuse("LICENSE is missing", "check-license", "--holder=" .. holder)
			expect((check("check-license", "--holder=" .. holder, "--file=NOTICE"))):toBe(true)
			expect((check("check-license", "--unknown=1"))):toBe(false)
		end)
	end)
	it("allows a consumer's own comment directives and still rejects other comments", function()
		project(function(write, check, refuse)
			write("a.luau", "--!strict\n-- selene: allow(unused)\nreturn 1\n")
			refuse("a.luau", "check-comments")
			expect((check("check-comments", "--allow=^%-%-%s*selene:"))):toBe(true)
			write("b.luau", "--!strict\n-- explanation\nreturn 1\n")
			refuse("b.luau", "check-comments", "--allow=^%-%-%s*selene:")
		end)
	end)
	it("finds a command result that is judged by its raw fields", function()
		project(function(write, check, refuse)
			local function judged(source: string, problem: string)
				write("input.luau", source)
				refuse("input.luau:" .. problem, "check-command-results")
			end
			for _, field in { "ok", "exitcode", "signal", "timedOut" } do
				judged("local result = run()\nreturn result." .. field .. "\n", "2 reads result." .. field)
				judged('return run()["' .. field .. '"]\n', "1 reads run()." .. field)
			end
			judged("return run().ok\n", "1 reads run().ok")
			write("input.verify.luau", "return run().ok\n")
			write("input.luau", "return Command.passed(run())\n")
			expect((check("check-command-results"))):toBe(true)
			write("made.luau.template", "return run().ok\n")
			write("input.luau", "return 1\n")
			expect((check("check-command-results"))):toBe(false)
		end)
	end)
	it("adds a consumer's leakage rules, exclusions and literal allowances", function()
		project(function(write, check, refuse)
			write("notes.md", "The harbour codename ships next.\n")
			expect((check("check-leakage"))):toBe(true)
			refuse("notes.md:1: private name", "check-leakage", "--deny=harbour%s+codename=private name")
			expect((check("check-leakage", "--deny=harbour%s+codename=private name", "--exclude=notes.md"))):toBe(true)
			expect(
				(check("check-leakage", "--deny=harbour%s+codename=private name", "--allow=notes.md=harbour codename"))
			):toBe(true)
			write("math.md", "Set a=b before the run.\n")
			refuse(
				"math.md:1: b=an equals sign splits at the first one",
				"check-leakage",
				"--deny=Set=b=an equals sign splits at the first one"
			)
			write("asset.luau", '--!strict\nreturn "rbx' .. 'assetid://123"\n')
			refuse("product asset identifier", "check-leakage")
		end)
	end)
end)
