--!strict
local Bdd = require("@verify/src/bdd")
local LaneProcess = require("./lib/lane-process")
local Verify = require("@verify/src/core")
local process = require("@std/process")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.it("lists a process tree parent first and leaves unrelated and ended processes out", function()
		local census = table.concat({
			"    1     0 Ss   188:52.03 /sbin/launchd",
			"   30    20 T+     0:00.10 server --listen  ",
			"   10     1 S      0:01.00 helper run",
			"   20    10 R+     0:02.00 sh -c work",
			"   40     1 S      0:03.00 other",
			"   21    10 Z      0:00.00 (defunct)",
			"unreadable row",
		}, "\n")
		local found: { string } = {}
		for _, entry in LaneProcess.tree(census, 10) do
			local state = if entry.stopped then "stopped" else "live"
			table.insert(found, ("%d<%d %s %s %s"):format(entry.pid, entry.parent, state, entry.cpu, entry.command))
		end
		expect(found):toEqual({
			"10<1 live 0:01.00 helper run",
			"20<10 live 0:02.00 sh -c work",
			"30<20 stopped 0:00.10 server --listen",
		})
		expect(LaneProcess.tree(census, 99)):toEqual({})
		expect(#LaneProcess.tree("0 0 S 0:00.00 kernel\n5 0 S 0:00.00 child\n", 0)):toBe(2)
	end)

	test.it("kills a whole process tree and refuses a process ID that names every process", function()
		local started = process.run({
			"/bin/sh",
			"-c",
			[[nohup sh -c 'sleep 43 & sleep 44 & wait' >/dev/null 2>&1 & echo $!]],
		})
		local root = assert(tonumber((started.stdout:gsub("%s", ""))))
		local tree = LaneProcess.processes(root)
		local waited = os.clock()
		while #tree < 3 and os.clock() - waited < 10 do
			tree = LaneProcess.processes(root)
		end
		expect(#tree):toBe(3)
		LaneProcess.killTree(root)
		for _, entry in tree do
			expect(LaneProcess.alive(entry.pid)):toBe(false)
		end
		expect(pcall(LaneProcess.killTree, 1)):toBe(false)
		expect(pcall(LaneProcess.killTree, 0)):toBe(false)
	end)
end
