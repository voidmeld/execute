--!strict

local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local fs = require("@std/fs")
local Luau = require("@std/luau")
local process = require("@std/process")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.it("generates and checks the complete notices for locked packages and place mounts", function()
		Temporary.run(Temporary.root(), "notices", function(repo)
			local output = "build/ThirdPartyNotices.luau"
			local project = "build/game.project.json"
			local license = 'Copyright "A"\r\n\nPermission ]=] ©\n'
			local notice = "# Third-party notices\n\n`Notice`\n"
			local function write(path: string, value: string)
				local parent = repo .. "/" .. assert(path:match("^(.*)/") or ".")
				if not fs.exists(parent) then
					fs.createDirectory(parent, { makeParents = true })
				end
				fs.writeStringToFile(repo .. "/" .. path, value)
			end
			local tool = tostring(process.cwd()) .. "/tools/package-notices.luau"
			local function run(...: string)
				return process.run(
					{ tostring(process.execPath()), "run", tool, output, ... },
					{ cwd = repo, env = { LOOM_HOME = repo .. "/loom" } }
				)
			end
			local function mount(name: string, path: string)
				write(
					project,
					([[{"tree":{"ReplicatedStorage":{"%s":{"$path":"%s"},"Library":{"$path":"../.lpm/draw@v1/src"}}}}]]):format(
						name,
						path
					)
				)
			end

			write(
				"pkg.lock.luau",
				[[return {
					dependencies = { draw = "draw@v1" },
					packages = {
						["draw@v1"] = { name = "draw", rev = "v1", installPath = "@pkg/draw-pin/src" },
						["helper@v2"] = { name = "helper", rev = "v2", installPath = "@pkg/helper-pin/." },
						["tool@local"] = { name = "tool", sourceKind = "path", source = "local/tool" },
					},
				}]]
			)
			for _, root in { "loom/store/draw-pin", "loom/store/helper-pin", "local/tool" } do
				write(root .. "/pkg.luau", 'return { package = { version = "0.1.0", metadata = { license = "MIT" } } }')
				write(root .. "/LICENSE", license)
			end
			write("loom/store/draw-pin/THIRD_PARTY_NOTICES.md", notice)
			write("loom/store/draw-pin/src/THIRD_PARTY_NOTICES", "Vendor notice\n")
			mount("ThirdPartyNotices", "ThirdPartyNotices.luau")

			test.expect(run("--check", project).ok):toBe(false)
			local generated = run()
			assert(generated.ok, generated.stderr)
			local bytes = fs.readFileToString(repo .. "/" .. output)
			local data = Luau.loadModule(repo .. "/" .. output, {})
			test.expect(data["draw@v1"].name):toBe("draw")
			test.expect(data["draw@v1"].version):toBe("v1")
			test.expect(data["draw@v1"].license):toBe("MIT")
			test.expect(data["draw@v1"].licenseText):toBe(license)
			test.expect(data["draw@v1"].thirdPartyNotices):toEqual({
				["THIRD_PARTY_NOTICES.md"] = notice,
				["src/THIRD_PARTY_NOTICES"] = "Vendor notice\n",
			})
			test.expect(data["helper@v2"].licenseText):toBe(license)
			test.expect(data["tool@local"].version):toBe("0.1.0")
			local checked = run("--check", project)
			assert(checked.ok, checked.stderr)
			mount("Notices", "ThirdPartyNotices.luau")
			test.expect(run("--check", project).stderr):toContain("ReplicatedStorage.ThirdPartyNotices")
			write(
				project,
				[[{"tree":{"ReplicatedStorage":{"ThirdPartyNotices":{"$path":"ThirdPartyNotices.luau"},"Library":{"$path":"../packages/unknown/src"}}}}]]
			)
			test.expect(run("--check", "--mirror", "packages", project).stderr)
				:toContain("without a package in pkg.lock.luau")
			write("loom/store/draw-pin/THIRD_PARTY_NOTICES.md", "Updated notice\n")
			test.expect(run("--check").stderr):toContain("absent or stale")
			test.expect(fs.readFileToString(repo .. "/" .. output)):toBe(bytes)
			test.expect(run().ok):toBe(true)
			test.expect(run("--check").ok):toBe(true)
			fs.remove(repo .. "/loom/store/helper-pin/LICENSE")
			test.expect(run().stderr):toContain("helper@v2 needs a nonempty")
			return true
		end)
	end)
end
