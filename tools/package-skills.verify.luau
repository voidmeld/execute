--!strict
local fs = require("@std/fs")
local Skills = require("./lib/package-skills")
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local process = require("@std/process")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("package skills", function()
		test.it("lists both skill layouts at their consumer pins and keeps the owner's guide", function()
			Temporary.run(Temporary.root(), "skill-catalog", function(repo)
				local function guide(pin: string, path: string)
					local dir = repo .. "/loom/store/" .. pin .. "/" .. path
					fs.createDirectory(dir, { makeParents = true })
					fs.writeStringToFile(
						dir .. "/SKILL.md",
						"---\nname: "
							.. assert(path:match("[^/]+$"))
							.. "\ndescription: Use when testing skills.\n---\n"
					)
				end
				guide("facet-pin", "skills/use-facet")
				guide("facet-pin", "skills/critique-ui")
				guide("facet-pin", "skills/compose")
				guide("compose-pin", ".agents/skills/compose")
				guide("execute-pin", ".agents/skills/execute-operate")
				guide("play-pin", ".agents/skills/play")
				guide("generate-pin", ".agents/skills/generate")
				guide("verify-direct", ".agents/skills/verify")
				guide("verify-transitive", ".agents/skills/verify")
				local lock = [[return {
					packages = {
						facet = { name = "facet", installPath = "@pkg/facet-pin/src" },
						compose = { name = "compose", installPath = "@pkg/compose-pin/." },
						execute = { name = "execute", installPath = "@pkg/execute-pin/." },
						play = { name = "play", installPath = "@pkg/play-pin/." },
						generate = { name = "generate", installPath = "@pkg/generate-pin/." },
						direct = { name = "verify", installPath = "@pkg/verify-direct/." },
						transitive = { name = "verify", installPath = "@pkg/verify-transitive/." },
					},
					devDependencies = { verify = "direct" },
				}]]
				local expected: { [string]: string } = {
					compose = "compose-pin/.agents/skills/compose",
					["execute-operate"] = "execute-pin/.agents/skills/execute-operate",
					["facet-critique-ui"] = "facet-pin/skills/critique-ui",
					["facet-use-facet"] = "facet-pin/skills/use-facet",
					generate = "generate-pin/.agents/skills/generate",
					play = "play-pin/.agents/skills/play",
					verify = "verify-direct/.agents/skills/verify",
				}
				fs.writeStringToFile(repo .. "/pkg.lock.luau", lock)
				local tool = tostring(process.cwd()) .. "/tools/package-skills.luau"
				local result = process.run(
					{ tostring(process.execPath()), "run", tool },
					{ cwd = repo, env = { LOOM_HOME = repo .. "/loom" } }
				)
				assert(result.ok, result.stderr)
				for _, root in { ".agents/skills", ".claude/skills" } do
					local catalog = repo .. "/" .. root
					test.expect(#fs.listDirectory(catalog)):toBe(7)
					for name, target in expected do
						test.expect(fs.readFileToString(catalog .. "/" .. name .. "/SKILL.md"))
							:toContain("store/" .. target .. "/SKILL.md")
					end
				end
				test.expect(Skills.prompt(fs, repo)):toBe(
					"Installed package skills: compose, execute-operate, facet-critique-ui, facet-use-facet, generate, play, verify. Load the skill that matches the work."
				)
				return true
			end)
		end)
		test.it("follows root and nested mounts across upgrades and removes only owned pointers", function()
			Temporary.run(Temporary.root(), "skills", function(repo)
				local tool = tostring(process.cwd()) .. "/tools/package-skills.luau"
				local function run(check: boolean?)
					local args = { tostring(process.execPath()), "run", tool }
					if check then
						table.insert(args, "--check")
					end
					return process.run(args, { cwd = repo, env = { LOOM_HOME = repo .. "/loom" } })
				end
				local function pin(version: string)
					fs.writeStringToFile(
						repo .. "/pkg.lock.luau",
						('return { packages = { lib = {name = "drawing", installPath = "@pkg/%s/src"}, nested = {name = "nested", installPath = "@pkg/other/."} } }'):format(
							version
						)
					)
				end
				for _, path in { "old/skills/design", "new/skills/design", "other/skills/read" } do
					local dir = repo .. "/loom/store/" .. path
					fs.createDirectory(dir, { makeParents = true })
					fs.writeStringToFile(
						dir .. "/SKILL.md",
						"---\nname: design\ndescription: Design a screen.\n---\nBody\n"
					)
				end
				pin("old")
				local handmade = repo .. "/.claude/skills/drawing-design"
				fs.createDirectory(handmade, { makeParents = true })
				fs.writeStringToFile(handmade .. "/SKILL.md", "local design")
				test.expect(run().ok):toBe(false)
				test.expect(fs.exists(repo .. "/.agents/skills/drawing-design")):toBe(false)
				test.expect(fs.readFileToString(handmade .. "/SKILL.md")):toBe("local design")
				fs.remove(handmade .. "/SKILL.md")
				local installed = run()
				assert(installed.ok, installed.stderr)
				local roots = { ".agents/skills", ".claude/skills" }
				for _, root in roots do
					local pointer = fs.readFileToString(repo .. "/" .. root .. "/drawing-design/SKILL.md")
					test.expect(pointer):toContain("name: drawing-design")
					test.expect(pointer):toContain("store/old/skills/design/SKILL.md")
					test.expect(fs.exists(repo .. "/" .. root .. "/nested-read/SKILL.md")):toBe(true)
				end
				pin("new")
				test.expect(run(true).ok):toBe(false)
				test.expect(run().ok):toBe(true)
				test.expect(run(true).ok):toBe(true)
				local folder = repo .. "/.claude/skills/drawing-design"
				test.expect(fs.readFileToString(folder .. "/SKILL.md")):toContain("store/new/skills/design/SKILL.md")
				fs.writeStringToFile(folder .. "/notes.md", "local notes")
				fs.remove(repo .. "/loom/store/new/skills/design/SKILL.md")
				fs.createDirectory(repo .. "/.agents/skills/local")
				fs.writeStringToFile(repo .. "/.agents/skills/local/SKILL.md", "hand-authored")
				test.expect(run().ok):toBe(true)
				test.expect(fs.exists(folder .. "/SKILL.md")):toBe(false)
				test.expect(fs.exists(folder .. "/notes.md")):toBe(true)
				test.expect(fs.exists(repo .. "/.agents/skills/drawing-design")):toBe(false)
				fs.writeStringToFile(repo .. "/pkg.lock.luau", "return {packages={}}")
				test.expect(run().ok):toBe(true)
				test.expect(fs.exists(repo .. "/.agents/skills/nested-read")):toBe(false)
				test.expect(fs.readFileToString(repo .. "/.agents/skills/local/SKILL.md")):toBe("hand-authored")
				return true
			end)
		end)
	end)
end
