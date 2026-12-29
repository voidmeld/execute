--!strict
local process = require("@lute/process")
local Temporary = require("@verify/src/checks").temporaryDirectory
local spec = require("./spec")
local Fixtures = require("./test-fixtures")
local CHECK = { "lute", "run", process.cwd() .. "/tools/check-agentic.luau", "policy" }
return spec(function(it, expect, describe)
	local routes = "\n## Where things are\n\n| Task | Search |\n| --- | --- |\n| Review | `rg -n review` |\n"
	type Body = (
		write: (path: string, text: string) -> string,
		check: () -> process.ProcessResult,
		reject: (...string) -> ()
	) -> ()
	local function fixture(prefix: string, body: Body)
		Temporary.run(process.cwd() .. "/.lute/tmp", prefix, function(dir)
			local function check()
				return process.run(CHECK, { cwd = dir })
			end
			body(Fixtures.writer(dir), check, function(...: string)
				local fail = check()
				expect(fail.ok):toBe(false)
				Fixtures.expectContains(fail.stdout, ...)
			end)
			return true
		end)
	end
	describe("agent instruction policy", function()
		it("checks navigation and skill identity independently of editorial checks", function()
			fixture("routes", function(write, check, reject)
				write("root.md", "[guide](guide.md)\n\n1. Keep evidence from 2026-12-07.\n")
				write("guide.md", "[run](run.luau)\n")
				write("run.luau", "")
				local skill = "---\nname: review\ndescription: Inspect evidence\n---\nKeep evidence from 2026-12-07.\n"
				write("review/SKILL.md", skill .. string.rep("detail ", 1000))
				write("policy", "checks routes\nroot root.md\nskill review/SKILL.md\ntarget run.luau\n")
				expect(check().ok):toBe(true)
				write("guide.md", "[run](missing.luau)\n")
				write("review/SKILL.md", (skill:gsub("name: review", "name: other")))
				reject("broken-link missing.luau", "missing-route run.luau", "skill-frontmatter")
			end)
		end)
		it(
			"charges exact bytes and distinguishes broken links, repeated prose, skill shape and absent routes",
			function()
				fixture("agentic", function(write, check, reject)
					local root = "[guide](guide.md)\n\nKeep evidence.\n" .. routes
					local desc = "Load when reviewing evidence."
					local size = #root + #desc
					write("root.md", root)
					write("guide.md", "[check](check.txt)\n")
					write("check.txt", "")
					local skill = "---\nname: review\ndescription: "
						.. desc
						.. "\n---\n1. Inspect evidence.\n## Never\n- Guess.\n"
					write("review/SKILL.md", skill)
					write(
						"policy",
						"root root.md\nbudget " .. size .. "\ndoc guide.md\nskill review/SKILL.md\ntarget check.txt\n"
					)
					local pass = check()
					expect(pass.ok):toBe(true)
					expect(pass.stdout):toContain(size .. "/" .. size)
					write("root.md", root .. "[missing](gone.md)\n")
					write("guide.md", "")
					write("review/SKILL.md", skill:gsub("name: review", "name: wrong") .. "Keep evidence.\n")
					reject("broken-link", "missing-route", "duplicate-sentence", "skill-frontmatter", "cold-budget")
				end)
			end
		)
		it("charges the larger skills folder once and names it", function()
			fixture("skill-folders", function(write, check, reject)
				local root = "[check](check.txt)\n\nKeep evidence.\n" .. routes
				local shared = "Load when reviewing evidence."
				local pointer = "Use when reviewing."
				local function skill(folder: string, desc: string)
					write(
						folder .. "/review/SKILL.md",
						("---\nname: review\ndescription: %s\n---\n1. Inspect %s evidence.\n## Never\n- Guess in %s.\n"):format(
							desc,
							folder,
							folder
						)
					)
				end
				local function charge(budget: number)
					write(
						"policy",
						"root root.md\nbudget "
							.. budget
							.. "\ntarget check.txt\nskill .agents/skills/review/SKILL.md\nskill .claude/skills/review/SKILL.md\n"
					)
				end
				write("root.md", root)
				write("check.txt", "")
				skill(".agents/skills", shared)
				skill(".claude/skills", pointer)
				local size = #root + #shared
				charge(size)
				local pass = check()
				expect(pass.ok):toBe(true)
				expect(pass.stdout):toContain(
					("cold-context %d/%d bytes with .agents/skills descriptions %d\n"):format(size, size, #shared)
				)
				charge(size - 1)
				reject(
					("cold-budget %d/%d bytes from root.md %d, .agents/skills descriptions %d charged, .claude/skills descriptions %d not charged\n"):format(
						size,
						size - 1,
						#root,
						#shared,
						#pointer
					)
				)
			end)
		end)
		it(
			"flags long sentences, unattributed dates, cold procedures, search-less routes, unlisted skills and unlinked references, then names the rerun",
			function()
				fixture("legible", function(write, check, reject)
					local root = "[guide](guide.md)\n\nOwner 2026-12-07: keep evidence.\n" .. routes
					write("root.md", root)
					write("guide.md", "[check](check.txt)\n")
					write("check.txt", "")
					write(
						"skills/review/SKILL.md",
						"---\nname: review\ndescription: Load when reviewing evidence.\n---\n"
							.. "1. Read the [detail](references/detail.md).\n## Never\n- Guess.\n"
					)
					write("skills/review/references/detail.md", "Detail.\n")
					local policy =
						"root root.md\nbudget 4096\ndoc guide.md\nskill skills/review/SKILL.md\ntarget check.txt\n"
					write("policy", policy)
					expect(check().ok):toBe(true)
					local long = string.rep("word ", 40) .. "end.\n"
					write("root.md", root:gsub("`rg %-n review`", "review") .. "1. Released 2026-12-07.\n\n" .. long)
					write("skills/other/SKILL.md", "")
					write("skills/review/references/extra.md", "Extra.\n")
					reject(
						"root.md:9: route-search",
						"root.md:10: calendar-date 2026-12-07",
						"root.md:10: cold-procedure",
						"root.md:12: long-sentence 41/40 words",
						"skills/other/SKILL.md:1: unlisted-skill",
						"skills/review/references/extra.md:1: skill-reference not linked from skills/review/SKILL.md",
						"6 findings.",
						"then rerun: lute run " .. process.cwd() .. "/tools/check-agentic.luau policy"
					)
					write("policy", policy .. "colder root.md\n")
					reject("policy:6: unknown field colder", "then rerun:")
				end)
			end
		)
		it("audits every reachable document unless excluded and reads inline code as one word", function()
			fixture("reachable", function(write, check, reject)
				local root = "[guide](guide.md), [other](other.md) and [notes](notes/study.md)\n\nKeep evidence.\n"
					.. routes
				write("root.md", root)
				write("guide.md", "Use `x? y` here. [run](run.luau)\n")
				write("other.md", "Avoid `x? y` here.\n")
				write("notes/study.md", "Published 2026-12-07.\n")
				write("run.luau", "")
				local policy = "root root.md\nbudget 4096\ntarget run.luau\n"
				write("policy", policy)
				reject(
					"guide.md:1: unlisted-doc",
					"other.md:1: unlisted-doc",
					"notes/study.md:1: unlisted-doc",
					"3 findings."
				)
				write("policy", policy .. "doc guide.md\ndoc other.md\nexclude notes/\n")
				expect(check().ok):toBe(true)
			end)
		end)
	end)
end)
