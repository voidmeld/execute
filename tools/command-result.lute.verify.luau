--!strict
local Bdd = require("@verify/src/bdd")
local Command = require("./lib/command-result")
local Promotion = require("./lib/promotion")
local PublishTargets = require("../extensions/roblox/publish-targets")
local Runner = require("./lib/check-runner")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local WorkerSetup = require("../extensions/luau/worker-setup")
local fs = require("@std/fs")
local process = require("@std/process")

local KILLED = { "/bin/sh", "-c", "echo partial; kill -KILL $$" }

local function run(command: { string }): process.ProcessResult
	return process.run(command)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.it("gives every ending of a real command one verdict", function()
		local cases: { { script: string, code: number, interruption: string? } } = {
			{ script = "exit 0", code = 0 },
			{ script = "exit 3", code = 3 },
			{ script = "kill -KILL $$", code = 137, interruption = "ended by signal 9" },
			{ script = "exec sleep 5", code = 124, interruption = "timed out" },
			{ script = "trap 'exit 0' TERM; sleep 5 & wait", code = 124, interruption = "timed out" },
			{ script = "trap 'exit 1' TERM; sleep 5 & wait", code = 124, interruption = "timed out" },
		}
		for _, case in cases do
			local raw = process.run({ "/bin/sh", "-c", case.script }, { timeout = 0.5 })
			local settled = Command.settle(raw)
			for _, result in { raw, settled, Command.settle(settled) } do
				expect(Command.code(result)):toBe(case.code)
				expect(Command.passed(result)):toBe(case.code == 0)
				expect(Command.timedOut(result)):toBe(case.code == 124)
				expect(Command.interruption(result)):toBe(case.interruption)
			end
			expect(settled.exitcode):toBe(case.code)
			expect(settled.ok):toBe(case.code == 0)
		end
	end)

	test.it("fails an ending that it cannot read", function()
		expect(Command.code({ exitcode = 0 })):toBe(0)
		expect(Command.code({ exitcode = 0, ok = false })):toBe(1)
		expect(Command.code({ exitcode = 0, signal = "unknown" })):toBe(128)
		expect(Command.code({ exitcode = 3, ok = false, signal = "9" })):toBe(137)
		local killed: Command.Ended = { exitcode = 0, signal = "9" }
		expect(Command.settle(killed)):toEqual({ exitcode = 137, signal = "9" })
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
