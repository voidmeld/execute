--!strict
local fs = require("@std/fs")
local Skills = require("./lib/package-skills")
local Fixtures = require("./test-fixtures")
local spec = require("./spec")
local process = require("@std/process")
local tool = tostring(process.cwd()) .. "/tools/package-skills.luau"
local function generate(repo: string, ...: string): process.ProcessResult
	return process.run(
		{ tostring(process.execPath()), "run", tool, ... },
		{ cwd = repo, env = { LOOM_HOME = repo .. "/loom" } }
	)
end
return spec(function(_, expect, describe, inDirectory)
	describe("package skills", function()
		inDirectory(
			"lists both skill layouts at their consumer pins and keeps the owner's guide",
			"skill-catalog",
			function(repo)
				local function guide(pin: string, path: string)
					Fixtures.writer(repo)(
						("loom/store/%s/%s/SKILL.md"):format(pin, path),
						("---\nname: %s\ndescription: Use when testing skills.\n---\n"):format(
							assert(path:match("[^/]+$"))
						)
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
				local result = generate(repo)
				assert(result.ok, result.stderr)
				for _, root in { ".agents/skills", ".claude/skills" } do
					local catalog = repo .. "/" .. root
					expect(#fs.listDirectory(catalog)):toBe(7)
					for name, target in expected do
						expect(fs.readFileToString(catalog .. "/" .. name .. "/SKILL.md")):toContain(
							"store/" .. target .. "/SKILL.md"
						)
					end
				end
				expect(Skills.prompt(fs, repo)):toBe(
					"Installed package skills: compose, execute-operate, facet-critique-ui, facet-use-facet, generate, play, verify. Load the skill that matches the work."
				)
			end
		)
		inDirectory(
			"follows root and nested mounts across upgrades and removes only owned pointers",
			"skills",
			function(repo)
				local write = Fixtures.writer(repo)
				local function run(...: string)
					return generate(repo, ...)
				end
				local function pin(version: string)
					write(
						"pkg.lock.luau",
						('return { packages = { lib = {name = "drawing", installPath = "@pkg/%s/src"}, nested = {name = "nested", installPath = "@pkg/other/."} } }'):format(
							version
						)
					)
				end
				for _, path in { "old/skills/design", "new/skills/design", "other/skills/read" } do
					write(
						"loom/store/" .. path .. "/SKILL.md",
						"---\nname: design\ndescription: Design a screen.\n---\nBody\n"
					)
				end
				pin("old")
				local handmade = write(".claude/skills/drawing-design/SKILL.md", "local design")
				expect(run().ok):toBe(false)
				expect(fs.exists(repo .. "/.agents/skills/drawing-design")):toBe(false)
				expect(fs.readFileToString(handmade)):toBe("local design")
				fs.remove(handmade)
				local installed = run()
				assert(installed.ok, installed.stderr)
				local roots = { ".agents/skills", ".claude/skills" }
				for _, root in roots do
					local pointer = fs.readFileToString(repo .. "/" .. root .. "/drawing-design/SKILL.md")
					expect(pointer):toContain("name: drawing-design")
					expect(pointer):toContain("store/old/skills/design/SKILL.md")
					expect(fs.exists(repo .. "/" .. root .. "/nested-read/SKILL.md")):toBe(true)
				end
				pin("new")
				expect(run("--check").ok):toBe(false)
				expect(run().ok):toBe(true)
				expect(run("--check").ok):toBe(true)
				local folder = repo .. "/.claude/skills/drawing-design"
				expect(fs.readFileToString(folder .. "/SKILL.md")):toContain("store/new/skills/design/SKILL.md")
				fs.writeStringToFile(folder .. "/notes.md", "local notes")
				fs.remove(repo .. "/loom/store/new/skills/design/SKILL.md")
				local authored = write(".agents/skills/local/SKILL.md", "hand-authored")
				expect(run().ok):toBe(true)
				expect(fs.exists(folder .. "/SKILL.md")):toBe(false)
				expect(fs.exists(folder .. "/notes.md")):toBe(true)
				expect(fs.exists(repo .. "/.agents/skills/drawing-design")):toBe(false)
				write("pkg.lock.luau", "return {packages={}}")
				expect(run().ok):toBe(true)
				expect(fs.exists(repo .. "/.agents/skills/nested-read")):toBe(false)
				expect(fs.readFileToString(authored)):toBe("hand-authored")
			end
		)
	end)
end)
