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
				reject(
					"broken-link missing.luau",
					"missing-route run.luau",
					"skill-frontmatter",
					"then rerun: lute run " .. CHECK[3] .. " policy"
				)
			end)
		end)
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
	end)
end)
