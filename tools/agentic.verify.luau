--!strict
local fs = require("@std/fs")
local process = require("@lute/process")
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("agent instruction policy", function()
		test.it("checks navigation and skill identity independently of editorial checks", function()
			local command = { "lute", "run", process.cwd() .. "/tools/check-agentic.luau", "policy" }
			Temporary.run(process.cwd() .. "/.lute/tmp", "routes", function(dir)
				fs.createDirectory(dir .. "/review")
				fs.writeStringToFile(dir .. "/root.md", "[guide](guide.md)\n\nKeep evidence.\n")
				fs.writeStringToFile(dir .. "/guide.md", "[run](run.luau)\n")
				fs.writeStringToFile(dir .. "/run.luau", "")
				local skill = "---\nname: review\ndescription: Inspect evidence\n---\nKeep evidence.\n"
				fs.writeStringToFile(dir .. "/review/SKILL.md", skill .. string.rep("detail ", 1000))
				fs.writeStringToFile(
					dir .. "/policy",
					"checks routes\nroot root.md\nskill review/SKILL.md\ntarget run.luau\n"
				)
				test.expect(process.run(command, { cwd = dir }).ok):toBe(true)
				fs.writeStringToFile(dir .. "/guide.md", "[run](missing.luau)\n")
				fs.writeStringToFile(dir .. "/review/SKILL.md", skill:gsub("name: review", "name: other"))
				local fail = process.run(command, { cwd = dir })
				test.expect(fail.ok):toBe(false)
				for _, rule in { "broken-link missing.luau", "missing-route run.luau", "skill-frontmatter" } do
					test.expect(fail.stdout:find(rule, 1, true) ~= nil):toBe(true)
				end
				return true
			end)
		end)
		test.it(
			"charges exact bytes and distinguishes broken links, repeated prose, skill shape and absent routes",
			function()
				local command = { "lute", "run", process.cwd() .. "/tools/check-agentic.luau", "policy" }
				Temporary.run(process.cwd() .. "/.lute/tmp", "agentic", function(dir)
					local root = "[guide](guide.md)\n\nKeep evidence.\n"
					local desc = "Load when reviewing evidence."
					local size = #root + #desc
					fs.createDirectory(dir .. "/review")
					fs.writeStringToFile(dir .. "/root.md", root)
					fs.writeStringToFile(dir .. "/guide.md", "[check](check.txt)\n")
					fs.writeStringToFile(dir .. "/check.txt", "")
					local skill = "---\nname: review\ndescription: "
						.. desc
						.. "\n---\n1. Inspect evidence.\n## Never\n- Guess.\n"
					fs.writeStringToFile(dir .. "/review/SKILL.md", skill)
					fs.writeStringToFile(
						dir .. "/policy",
						"root root.md\nbudget " .. size .. "\nskill review/SKILL.md\ntarget check.txt\n"
					)
					local pass = process.run(command, { cwd = dir })
					test.expect(pass.ok):toBe(true)
					test.expect(pass.stdout:find(size .. "/" .. size, 1, true) ~= nil):toBe(true)
					fs.writeStringToFile(dir .. "/root.md", root .. "[missing](gone.md)\n")
					fs.writeStringToFile(dir .. "/guide.md", "")
					fs.writeStringToFile(
						dir .. "/review/SKILL.md",
						skill:gsub("name: review", "name: wrong") .. "Keep evidence.\n"
					)
					local fail = process.run(command, { cwd = dir })
					test.expect(fail.ok):toBe(false)
					for _, rule in
						{ "broken-link", "missing-route", "duplicate-sentence", "skill-frontmatter", "cold-budget" }
					do
						test.expect(fail.stdout:find(rule, 1, true) ~= nil):toBe(true)
					end
					return true
				end)
			end
		)
	end)
end
