--!strict
local fs = require("@std/fs")
local process = require("@lute/process")
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local routes = "\n## Where things are\n\n| Task | Search |\n| --- | --- |\n| Review | `rg -n review` |\n"
	test.describe("agent instruction policy", function()
		test.it("checks navigation and skill identity independently of editorial checks", function()
			local command = { "lute", "run", process.cwd() .. "/tools/check-agentic.luau", "policy" }
			Temporary.run(process.cwd() .. "/.lute/tmp", "routes", function(dir)
				fs.createDirectory(dir .. "/review")
				fs.writeStringToFile(dir .. "/root.md", "[guide](guide.md)\n\n1. Keep evidence from 2026-12-07.\n")
				fs.writeStringToFile(dir .. "/guide.md", "[run](run.luau)\n")
				fs.writeStringToFile(dir .. "/run.luau", "")
				local skill = "---\nname: review\ndescription: Inspect evidence\n---\nKeep evidence from 2026-12-07.\n"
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
					local root = "[guide](guide.md)\n\nKeep evidence.\n" .. routes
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
						"root root.md\nbudget " .. size .. "\ndoc guide.md\nskill review/SKILL.md\ntarget check.txt\n"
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
		test.it("charges the larger skills folder once and names it", function()
			local command = { "lute", "run", process.cwd() .. "/tools/check-agentic.luau", "policy" }
			Temporary.run(process.cwd() .. "/.lute/tmp", "skill-folders", function(dir)
				local root = "[check](check.txt)\n\nKeep evidence.\n" .. routes
				local shared = "Load when reviewing evidence."
				local pointer = "Use when reviewing."
				local function skill(folder: string, desc: string)
					fs.createDirectory(dir .. "/" .. folder .. "/review", { makeParents = true })
					fs.writeStringToFile(
						dir .. "/" .. folder .. "/review/SKILL.md",
						"---\nname: review\ndescription: "
							.. desc
							.. "\n---\n1. Inspect "
							.. folder
							.. " evidence.\n## Never\n- Guess in "
							.. folder
							.. ".\n"
					)
				end
				local function check(budget: number)
					fs.writeStringToFile(
						dir .. "/policy",
						"root root.md\nbudget "
							.. budget
							.. "\ntarget check.txt\nskill .agents/skills/review/SKILL.md\nskill .claude/skills/review/SKILL.md\n"
					)
					return process.run(command, { cwd = dir })
				end
				fs.writeStringToFile(dir .. "/root.md", root)
				fs.writeStringToFile(dir .. "/check.txt", "")
				skill(".agents/skills", shared)
				skill(".claude/skills", pointer)
				local size = #root + #shared
				local pass = check(size)
				test.expect(pass.ok):toBe(true)
				test.expect(
					pass.stdout:find(
						("cold-context %d/%d bytes with .agents/skills descriptions %d\n"):format(size, size, #shared),
						1,
						true
					) ~= nil
				):toBe(true)
				local fail = check(size - 1)
				test.expect(fail.ok):toBe(false)
				test.expect(
					fail.stdout:find(
						("cold-budget %d/%d bytes from root.md %d, .agents/skills descriptions %d charged, .claude/skills descriptions %d not charged\n"):format(
							size,
							size - 1,
							#root,
							#shared,
							#pointer
						),
						1,
						true
					) ~= nil
				):toBe(true)
				return true
			end)
		end)
		test.it(
			"flags long sentences, unattributed dates, cold procedures, search-less routes, unlisted skills and unlinked references, then names the rerun",
			function()
				local command = { "lute", "run", process.cwd() .. "/tools/check-agentic.luau", "policy" }
				Temporary.run(process.cwd() .. "/.lute/tmp", "legible", function(dir)
					local root = "[guide](guide.md)\n\nOwner 2026-12-07: keep evidence.\n" .. routes
					fs.createDirectory(dir .. "/skills")
					fs.createDirectory(dir .. "/skills/review")
					fs.createDirectory(dir .. "/skills/review/references")
					fs.writeStringToFile(dir .. "/root.md", root)
					fs.writeStringToFile(dir .. "/guide.md", "[check](check.txt)\n")
					fs.writeStringToFile(dir .. "/check.txt", "")
					fs.writeStringToFile(
						dir .. "/skills/review/SKILL.md",
						"---\nname: review\ndescription: Load when reviewing evidence.\n---\n"
							.. "1. Read the [detail](references/detail.md).\n## Never\n- Guess.\n"
					)
					fs.writeStringToFile(dir .. "/skills/review/references/detail.md", "Detail.\n")
					local policy =
						"root root.md\nbudget 4096\ndoc guide.md\nskill skills/review/SKILL.md\ntarget check.txt\n"
					fs.writeStringToFile(dir .. "/policy", policy)
					local pass = process.run(command, { cwd = dir })
					test.expect(pass.ok):toBe(true)
					local long = string.rep("word ", 40) .. "end.\n"
					fs.writeStringToFile(
						dir .. "/root.md",
						root:gsub("`rg %-n review`", "review") .. "1. Released 2026-12-07.\n\n" .. long
					)
					fs.createDirectory(dir .. "/skills/other")
					fs.writeStringToFile(dir .. "/skills/other/SKILL.md", "")
					fs.writeStringToFile(dir .. "/skills/review/references/extra.md", "Extra.\n")
					local fail = process.run(command, { cwd = dir })
					test.expect(fail.ok):toBe(false)
					for _, finding in
						{
							"root.md:9: route-search",
							"root.md:10: calendar-date 2026-12-07",
							"root.md:10: cold-procedure",
							"root.md:12: long-sentence 41/40 words",
							"skills/other/SKILL.md:1: unlisted-skill",
							"skills/review/references/extra.md:1: skill-reference not linked from skills/review/SKILL.md",
							"6 findings.",
							"then rerun: lute run " .. process.cwd() .. "/tools/check-agentic.luau policy",
						}
					do
						test.expect(fail.stdout:find(finding, 1, true) ~= nil):toBe(true)
					end
					fs.writeStringToFile(dir .. "/policy", policy .. "colder root.md\n")
					local refused = process.run(command, { cwd = dir })
					test.expect(refused.ok):toBe(false)
					test.expect(refused.stdout:find("policy:6: unknown field colder", 1, true) ~= nil):toBe(true)
					test.expect(refused.stdout:find("then rerun:", 1, true) ~= nil):toBe(true)
					return true
				end)
			end
		)
		test.it("audits every reachable document unless excluded and reads inline code as one word", function()
			local command = { "lute", "run", process.cwd() .. "/tools/check-agentic.luau", "policy" }
			Temporary.run(process.cwd() .. "/.lute/tmp", "reachable", function(dir)
				local root = "[guide](guide.md), [other](other.md) and [notes](notes/study.md)\n\nKeep evidence.\n"
					.. routes
				fs.createDirectory(dir .. "/notes")
				fs.writeStringToFile(dir .. "/root.md", root)
				fs.writeStringToFile(dir .. "/guide.md", "Use `x? y` here. [run](run.luau)\n")
				fs.writeStringToFile(dir .. "/other.md", "Avoid `x? y` here.\n")
				fs.writeStringToFile(dir .. "/notes/study.md", "Published 2026-12-07.\n")
				fs.writeStringToFile(dir .. "/run.luau", "")
				local policy = "root root.md\nbudget 4096\ntarget run.luau\n"
				fs.writeStringToFile(dir .. "/policy", policy)
				local fail = process.run(command, { cwd = dir })
				test.expect(fail.ok):toBe(false)
				for _, finding in
					{
						"guide.md:1: unlisted-doc",
						"other.md:1: unlisted-doc",
						"notes/study.md:1: unlisted-doc",
						"3 findings.",
					}
				do
					test.expect(fail.stdout:find(finding, 1, true) ~= nil):toBe(true)
				end
				fs.writeStringToFile(dir .. "/policy", policy .. "doc guide.md\ndoc other.md\nexclude notes/\n")
				local pass = process.run(command, { cwd = dir })
				test.expect(pass.ok):toBe(true)
				return true
			end)
		end)
	end)
end
