--!strict
local Bdd = require("@verify/src/bdd")
local LandHost = require("./lib/land-host")
local Promotion = require("./lib/promotion")
local PublishTargets = require("../extensions/roblox/publish-targets")
local Runner = require("./lib/check-runner")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local WorkerSetup = require("../extensions/luau/worker-setup")
local exitCode = require("./lib/exit-code")
local fs = require("@std/fs")
local process = require("@std/process")

local KILLED = { "/bin/sh", "-c", "echo partial; kill -KILL $$" }

local function run(command: { string }): process.ProcessResult
	return process.run(command)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.it("gives a killed or timed out command a failing exit code", function()
		expect(exitCode({ exitcode = 0 })):toBe(0)
		expect(exitCode({ exitcode = 3, ok = false, signal = "9" })):toBe(3)
		expect(exitCode({ exitcode = 0, ok = false })):toBe(1)
		expect(exitCode(process.run({ "true" }))):toBe(0)
		expect(exitCode(process.run(KILLED))):toBe(137)
		expect(exitCode(process.run({ "sleep", "5" }, { timeout = 0.2 }))):toBe(124)
	end)

	test.it("never counts a killed command as a pass", function()
		local result = Runner.run({
			label = "check",
			log = function() end,
			run = function()
				return process.run(KILLED)
			end,
		})
		expect(result.exitcode):toBe(137)
		expect(Runner.detail(result)):toBe("ended by signal 9\npartial\n")
		expect(Promotion.parallel({ KILLED }, run)[1].exitcode):toBe(137)
		expect(WorkerSetup.commandStep("install", KILLED, run).status):toBe("FAIL")
		local target: PublishTargets.Target =
			{ name = "one", universeId = "1", placeId = "2", project = "default.project.json", output = "a.rbxl" }
		local build = PublishTargets.build({ target }, function()
			return process.run(KILLED)
		end)[1]
		expect(build.ok):toBe(false)
		expect(build.detail):toBe("build_exit_137:partial")
	end)

	test.it("fails a landing check that is killed", function()
		Temporary.run(Temporary.root(), "killed-check", function(root)
			local host = LandHost.new({
				conflicts = {},
				timeout = function()
					return 60
				end,
				summary = function(text)
					return text
				end,
				releaseRunning = function()
					return false
				end,
				releaseLog = function()
					return root .. "/release.log"
				end,
			}, {
				repo = root,
				worktree = root,
				branch = "work/lane",
				main = "main",
				remote = "origin",
				setup = { "true" },
				check = KILLED,
			})
			expect(host.run(KILLED, root).exitcode):toBe(137)
			return true
		end)
	end)

	test.it("keeps both sides when the merge tool dies while the row driver runs it", function()
		Temporary.run(Temporary.root(), "killed-merge", function(root)
			fs.createDirectory(root .. "/bin")
			fs.writeStringToFile(root .. "/bin/git", "#!/bin/sh\necho partial\nkill -KILL $$\n")
			assert(process.run({ "chmod", "+x", root .. "/bin/git" }).ok)
			fs.writeStringToFile(root .. "/base", "one\n")
			fs.writeStringToFile(root .. "/ours", "two\n")
			fs.writeStringToFile(root .. "/theirs", "three\n")
			local env = table.clone(process.env)
			env.PATH = tostring(process.cwd()) .. "/" .. root .. "/bin:" .. (env.PATH or "")
			if root:sub(1, 1) == "/" then
				env.PATH = root .. "/bin:" .. (process.env.PATH or "")
			end
			local merged = process.run({
				tostring(process.execPath()),
				"run",
				"tools/merge-rows.luau",
				root .. "/base",
				root .. "/ours",
				root .. "/theirs",
			}, { env = env })
			expect(merged.ok):toBe(false)
			expect(merged.stderr):toContain("git merge-file did not finish")
			expect(fs.readFileToString(root .. "/ours")):toBe("two\n")
			return true
		end)
	end)
end
