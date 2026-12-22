--!strict

local fs = require("@std/fs")
local process = require("@std/process")
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.it("reports a stale pin, a moved tag and an unreachable remote in the scheduled run's summary", function()
		Temporary.run(Temporary.root(), "ecosystem-pins", function(root)
			local workflow = fs.readFileToString(".github/workflows/ecosystem-pins.yml")
			local block = assert(workflow:match("latest releases\n        run: |\n(.*)$"))
			fs.writeStringToFile(root .. "/step.sh", (("\n" .. block):gsub("\n          ", "\n")))
			fs.createDirectory(root .. "/bin")
			fs.writeStringToFile(
				root .. "/bin/lute",
				'#!/bin/sh\ntest "$*" = "run tools/check-ecosystem-pins.luau" || exit 9\necho "to stdout"\necho "to stderr" >&2\nexit "$PIN_STATUS"\n'
			)
			assert(process.run({ "chmod", "+x", root .. "/bin/lute" }).ok)
			local function step(status: string): (process.ProcessResult, string)
				local summary = root .. "/summary-" .. status
				fs.writeStringToFile(summary, "")
				local env: { [string]: string } = {}
				for name, value in process.env do
					env[name] = value
				end
				env.PATH = root .. "/bin:" .. (env.PATH or "")
				env.RUNNER_TEMP = root
				env.GITHUB_STEP_SUMMARY = summary
				env.PIN_STATUS = status
				return process.run({ "bash", "-e", root .. "/step.sh" }, { env = env }), fs.readFileToString(summary)
			end
			local current, quiet = step("0")
			expect(current.ok):toBe(true)
			expect(current.stdout):toContain("to stdout")
			expect(quiet):toBe("")
			local stale, summary = step("1")
			expect(stale.exitcode):toBe(1)
			expect(summary):toBe("### Ecosystem pins need attention\n\n```\nto stdout\nto stderr\n```\n")
			return true
		end)
	end)

	test.it("compares the pins without installed packages or SDK types", function()
		Temporary.run(Temporary.root(), "ecosystem-pins-bare", function(root)
			local listed = process.run({ "git", "ls-files", "-z", "--", "tools", "extensions", ".config.luau" })
			for path in listed.stdout:gmatch("[^%z]+") do
				if fs.exists(path) then
					local full = root .. "/tree/" .. path
					fs.createDirectory(assert(full:match("^(.*)/")), { makeParents = true })
					fs.copy(path, full)
				end
			end
			fs.createDirectory(root .. "/home")
			local env: { [string]: string } = {}
			for name, value in process.env do
				env[name] = value
			end
			env.HOME = root .. "/home"
			local result = process.run({
				tostring(process.execPath()),
				"run",
				"tools/check-ecosystem-pins.luau",
				"--unknown",
			}, { cwd = root .. "/tree", env = env })
			expect(result.ok):toBe(false)
			expect(result.stdout .. result.stderr):toContain("usage: lute run tools/check-ecosystem-pins.luau")
			return true
		end)
	end)
end
