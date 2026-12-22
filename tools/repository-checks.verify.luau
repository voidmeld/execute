--!strict

local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local process = require("@std/process")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	local lute = tostring(process.execPath())
	local tools = tostring(process.cwd()) .. "/tools/"

	local function project(body: (repo: string, check: (name: string, ...string) -> (boolean, string)) -> ())
		Temporary.run(Temporary.root(), "repository-checks", function(repo)
			assert(process.run({ "git", "init", "-q", "-b", "main" }, { cwd = repo }).ok)
			body(repo, function(name: string, ...: string): (boolean, string)
				assert(process.run({ "git", "add", "-A" }, { cwd = repo }).ok)
				local result = process.run({ lute, "run", tools .. name .. ".luau", ... }, { cwd = repo })
				return result.ok, result.stdout .. result.stderr
			end)
			return true
		end)
	end

	test.it("checks a consumer's MIT license under its own copyright line", function()
		project(function(repo, check)
			local holder = "Copyright (c) 2031 Example Maintainers"
			local own = fs.readFileToString("LICENSE")
			local text = own:gsub("Copyright %(c%) [^\n]+", holder, 1)
			fs.writeStringToFile(repo .. "/LICENSE", text)
			expect((check("check-license", "--holder=" .. holder))):toBe(true)
			local defaulted, wrong = check("check-license")
			expect(defaulted):toBe(false)
			expect(wrong):toContain("must be the exact MIT license text under the line")
			fs.writeStringToFile(repo .. "/NOTICE", text)
			fs.remove(repo .. "/LICENSE")
			local missing, absent = check("check-license", "--holder=" .. holder)
			expect(missing):toBe(false)
			expect(absent):toContain("LICENSE is missing")
			expect((check("check-license", "--holder=" .. holder, "--file=NOTICE"))):toBe(true)
			expect((check("check-license", "--unknown=1"))):toBe(false)
		end)
	end)

	test.it("allows a consumer's own comment directives and still rejects other comments", function()
		project(function(repo, check)
			fs.writeStringToFile(repo .. "/a.luau", "--!strict\n-- selene: allow(unused)\nreturn 1\n")
			local ok, output = check("check-comments")
			expect(ok):toBe(false)
			expect(output):toContain("a.luau")
			expect((check("check-comments", "--allow=^%-%-%s*selene:"))):toBe(true)
			fs.writeStringToFile(repo .. "/b.luau", "--!strict\n-- explanation\nreturn 1\n")
			local still, why = check("check-comments", "--allow=^%-%-%s*selene:")
			expect(still):toBe(false)
			expect(why):toContain("b.luau")
		end)
	end)

	test.it("finds a command result that is judged by its raw fields", function()
		project(function(repo, check)
			local function judged(source: string): (boolean, string)
				fs.writeStringToFile(repo .. "/input.luau", source)
				return check("check-command-results")
			end
			for _, field in { "ok", "exitcode", "signal", "timedOut" } do
				local ok, output = judged("local result = run()\nreturn result." .. field .. "\n")
				expect(ok):toBe(false)
				expect(output):toContain("input.luau:2 reads result." .. field)
			end
			local direct, output = judged("return run().ok\n")
			expect(direct):toBe(false)
			expect(output):toContain("input.luau:1 reads (expression).ok")
			fs.writeStringToFile(repo .. "/input.verify.luau", "return run().ok\n")
			expect((judged("return Command.passed(run())\n"))):toBe(true)
		end)
	end)

	test.it("adds a consumer's leakage rules, exclusions and literal allowances", function()
		project(function(repo, check)
			fs.writeStringToFile(repo .. "/notes.md", "The harbour codename ships next.\n")
			expect((check("check-leakage"))):toBe(true)
			local ok, output = check("check-leakage", "--deny=harbour%s+codename=private name")
			expect(ok):toBe(false)
			expect(output):toContain("notes.md:1: private name")
			expect((check("check-leakage", "--deny=harbour%s+codename=private name", "--exclude=notes.md"))):toBe(true)
			expect(
				(check("check-leakage", "--deny=harbour%s+codename=private name", "--allow=notes.md=harbour codename"))
			):toBe(true)
			fs.writeStringToFile(repo .. "/math.md", "Set a=b before the run.\n")
			local hit, why = check("check-leakage", "--deny=Set=b=an equals sign splits at the first one")
			expect(hit):toBe(false)
			expect(why):toContain("math.md:1: b=an equals sign splits at the first one")
			fs.writeStringToFile(repo .. "/asset.luau", '--!strict\nreturn "rbx' .. 'assetid://123"\n')
			local shipped, material = check("check-leakage")
			expect(shipped):toBe(false)
			expect(material):toContain("product asset identifier")
		end)
	end)
end
