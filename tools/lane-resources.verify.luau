--!strict
local Double = require("./test-double")
local fs = require("@std/fs")
local spec = require("./spec")
local Queue = require("./lib/lane-operations")
local LandQueue = require("./lib/land-queue")
local process = require("@std/process")
local Fixtures = require("./test-fixtures")
local lanePolicy = Fixtures.lanePolicy
local simulateProcesses = Fixtures.simulateProcesses
local laneHost = Fixtures.laneWorld
local extraHarness = Fixtures.extraHarness
local installSkill = Fixtures.installSkill
return spec(function(it, expect, describe, inDirectory)
	describe("configured lane operations", function()
		inDirectory(
			"refuses unchecked briefs, reports stalls and protects live resources from other callers",
			"lane-guards",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				for _, path in { root .. "/queue", root .. "/doing", trees .. "/busy", trees .. "/done" } do
					fs.createDirectory(path, { makeParents = true })
				end
				local printed: { string } = {}
				local signals: { string } = {}
				local owners: { [number]: string } = { [4] = "d", [5] = "a", [6] = "b", [7] = "c", [8] = "e" }
				local deps = laneHost("m", "s", printed)
				deps.identity = function(id: number)
					return owners[id]
				end
				deps.helpers = function(): { [string]: boolean }
					return { helped = true }
				end
				deps.resources = function(): { Queue.ResourceProcess }
					return {
						{ pid = 4, age = 60, path = trees .. "/helped/place.file" },
						{ pid = 5, age = 60, path = trees .. "/busy/place.file" },
						{ pid = 6, age = 60, path = trees .. "/done/place.file" },
						{ pid = 7, age = 900 },
						{ pid = 8, age = 60, path = repo .. "/elsewhere/place.file" },
					}
				end
				deps.signal = function(id: number, signal: string)
					table.insert(signals, signal .. " " .. id)
					owners[id] = nil
					return true
				end
				deps.modified = function(path: string)
					return if path:find("/old.txt", 1, true) then 1000 else 4900
				end
				deps.behind = function(_, revision)
					return if revision == "abcdef1" then 3 elseif revision == "abcdef2" then 99 else nil
				end
				local policy = lanePolicy(1)
				policy.owners = { roots = {}, orphanAge = 1800, markers = "doing" }
				policy.premise = { behind = 10 }
				policy.stall = { waiting = 3600, resource = 600 }
				local function brief(name: string, premise: string): string
					local file = root .. "/queue/" .. name .. ".txt"
					fs.writeStringToFile(file, "editor: no\ncap: 10m\nmodel: heavy\n" .. premise .. "Work.\n")
					return file
				end
				local old = brief("old", "verified: abcdef1\n")
				local missing = brief("missing", "")
				brief("stale", "verified: abcdef2\n")
				brief("unknown", "verified: fffffff\n")
				brief("fresh", "verified: abcdef1\n")
				fs.writeStringToFile(root .. "/doing/busy.txt", "editor: yes\nverified: abcdef2\n")
				fs.writeStringToFile(root .. "/doing/blind.txt", "editor: yes\n")
				Queue.run(policy, "tick", repo, trees, deps)
				local output = table.concat(printed, "\n")
				expect(output):toContain("INVALID missing.txt: name the commit")
				expect(output):toContain("INVALID stale.txt: verified commit abcdef2 is 99 commits behind trunk")
				expect(output):toContain("INVALID unknown.txt: verified commit fffffff is not on trunk")
				expect(output):toContain("INVALID doing/blind.txt: name the commit")
				expect(output):toContain("STALLED old waited 4000s")
				expect(output):toContain("STALLED editor PID 7 has had no open document for 900s")
				expect(output:find("busy.txt", 1, true)):toBeNil()
				expect(output:find("STALLED fresh", 1, true)):toBeNil()
				Queue.run(policy, "admit", repo, trees, deps, old)
				local caller = repo
				deps.realpath = function(directory)
					return if directory == "." then caller else directory
				end
				local function refused(action: string, target: string): string
					local ok, problem = pcall(Queue.run, policy, action, repo, trees, deps, target, nil)
					expect(ok):toBe(false)
					return tostring(problem)
				end
				expect(refused("admit", missing)):toContain("name the commit")
				expect(refused("close", "4")):toContain("belongs to helped, which has not finished")
				expect(refused("close", "5")):toContain("belongs to busy, which has not finished")
				caller = trees .. "/busy-peer"
				expect(refused("close", "5")):toContain("belongs to busy, which has not finished")
				expect(refused("close", "7")):toContain("no open document in a lane worktree")
				expect(refused("close", "8")):toContain("no open document in a lane worktree")
				expect(refused("close", "9")):toContain("is not one of the editor processes")
				expect(signals):toEqual({})
				Queue.run(policy, "close", repo, trees, deps, "6")
				expect(signals):toEqual({ "TERM 6" })
				caller = trees .. "/busy/nested"
				Queue.run(policy, "close", repo, trees, deps, "5")
				expect(signals):toEqual({ "TERM 6", "TERM 5" })
				deps.withExternalClose = function(resource: Queue.ResourceProcess, close: () -> string?): string?
					return if resource.pid == 7 then close() else "reserved"
				end
				expect(refused("close", "8")):toContain("reserved")
				Queue.run(policy, "close", repo, trees, deps, "7")
				expect(signals):toEqual({ "TERM 6", "TERM 5", "TERM 7" })
				policy.premise = nil
				Queue.run(policy, "admit", repo, trees, deps, missing)
			end
		)
		inDirectory(
			"holds or resumes a queued brief whose worktree already exists without stopping the tick",
			"lane-retained",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				for _, path in
					{ root .. "/queue", root .. "/reports", trees .. "/kept", trees .. "/stale", trees .. "/done" }
				do
					fs.createDirectory(path, { makeParents = true })
				end
				for _, name in { "fresh", "kept", "stale", "done", "gone" } do
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: no\ncap: 10m\nmodel: heavy\nWork.\n"
					)
				end
				fs.writeStringToFile(root .. "/reports/done.txt", "Done.\n")
				fs.writeStringToFile(root .. "/reports/gone.txt", "Done.\n")
				local live: { [number]: string } = {}
				local starts: { string } = {}
				local inputs: { [string]: string } = {}
				local printed: { string } = {}
				local deps = laneHost("m", "s", printed, true)
				deps.now = Double.returns(1000)
				deps.secondary = extraHarness()
				simulateProcesses(deps, live, function(argv, cwd)
					local name = assert(cwd:match("([^/]+)$"))
					table.insert(starts, name)
					inputs[name] = argv[5]
				end)
				deps.ahead = function(_, branch, trunk)
					assert(trunk == "trunk")
					return if branch == "work/kept" then 2 else 0
				end
				local policy = lanePolicy(1)
				local ok, problem = pcall(Queue.run, policy, "tick", repo, trees, deps, nil, nil)
				expect(problem):toBeNil()
				expect(ok):toBe(true)
				expect(starts):toEqual({ "kept", "fresh" })
				local input = fs.readFileToString(inputs.kept)
				expect(input):toContain("Continue from the commits")
				expect(input):toContain(os.date("!%Y-%m-%d %H:%M:%S UTC", 1600))
				local output = table.concat(printed, "\n")
				expect(output):toContain("HELD stale: worktree already exists with no lane commits")
				expect(output):toContain("HELD done: queued brief already has a report")
				expect(output):toContain("HELD gone: queued brief already has a report")
				Queue.run(policy, "tick", repo, trees, deps)
				expect(starts):toEqual({ "kept", "fresh" })
				table.clear(printed)
				Queue.run(policy, "status", repo, trees, deps)
				expect(table.concat(printed, "\n")):toContain("stale\theld\t")
			end
		)
		inDirectory(
			"resumes a claimed lane without a report after a host restart in place with its original cap",
			"lane-restart",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				for _, path in
					{
						root .. "/queue",
						root .. "/doing",
						root .. "/reports",
						trees .. "/dead",
						trees .. "/reported",
						trees .. "/watched",
					}
				do
					fs.createDirectory(path, { makeParents = true })
				end
				local function before(file: string)
					assert(process.run({ "touch", "-t", "202001010000", file }).ok)
				end
				local function claimed(name: string, header: string)
					local file = root .. "/doing/" .. name .. ".txt"
					fs.writeStringToFile(file, "editor: no\ncap: 20m\n" .. header .. "Work.\n")
					before(file)
				end
				claimed("dead", "model: light\n")
				claimed("reported", "model: heavy\n")
				claimed("watched", "model: heavy\n")
				claimed("unplaced", "model: heavy\n")
				fs.writeStringToFile(root .. "/reports/reported.txt", "Done.\n")
				fs.writeStringToFile(root .. "/queue/late.txt", "editor: no\ncap: 20m\nmodel: heavy\nWork.\n")
				before(root .. "/queue/late.txt")
				local now = 1700000000
				local live: { [number]: string } = {}
				local starts: { string } = {}
				local printed: { string } = {}
				local deps = laneHost("m", "s", printed, true)
				deps.bootTime = Double.returns(1600000000)
				deps.modified = function(path: string)
					local ok, metadata = pcall(fs.metadata, path)
					return if ok then math.floor(metadata.modified:toSeconds()) else nil
				end
				deps.now = function()
					return now
				end
				deps.helpers = function(): { [string]: boolean }
					return { watched = false }
				end
				deps.secondary = {
					engine = "extra",
					models = { heavy = "h", medium = "mid", light = "s" },
					reportOnStdout = false,
					args = function(_, _, model: string)
						return { model }
					end,
					exhaustedUntil = Double.returns(nil),
				}
				simulateProcesses(deps, live, function(argv, cwd)
					table.insert(starts, assert(cwd:match("([^/]+)$")) .. "/" .. argv[#argv])
				end)
				local policy = lanePolicy(2)
				policy.owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true }
				Queue.run(policy, "claim", repo, trees, deps, "late")
				Queue.run(policy, "tick", repo, trees, deps)
				expect(starts):toEqual({ "dead/s" })
				expect(table.concat(printed, "\n")):toContain("RESUMING dead")
				expect(fs.exists(root .. "/doing/dead.txt")):toBe(false)
				for _, name in { "reported", "watched", "unplaced", "late" } do
					expect(fs.exists(root .. "/doing/" .. name .. ".txt")):toBe(true)
				end
				local input = fs.readFileToString(root .. "/reports/dead.resume")
				expect(input):toContain("Continue from the commits")
				expect(input):toContain(os.date("!%Y-%m-%d %H:%M:%S UTC", now + 1200))
				now += 60
				Queue.run(policy, "tick", repo, trees, deps)
				expect(starts):toEqual({ "dead/s" })
			end
		)
		it("picks a tier's effort and leaves it unset when the harness names none", function()
			expect(Queue.effort({ heavy = "xhigh", light = "low" }, "heavy")):toBe("xhigh")
			expect(Queue.effort({ heavy = "xhigh", light = "low" }, "light")):toBe("low")
			expect(Queue.effort({ heavy = "xhigh" }, "medium")):toBe(nil)
			expect(Queue.effort(nil, "heavy")):toBe(nil)
			expect(Queue.effort({ heavy = "xhigh" }, "heavy", "low")):toBe("low")
			expect(Queue.effort(nil, "light", "high")):toBe("high")
		end)
		inDirectory(
			"requires a model tier and prints the native helper prompt from the brief alone",
			"lane-prompt",
			function(repo)
				installSkill(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				for _, path in { root .. "/queue", root .. "/doing" } do
					fs.createDirectory(path, { makeParents = true })
				end
				local printed: { string } = {}
				local deps = laneHost("h", "s", printed)
				deps.primary.efforts = { medium = "high" }
				local policy = lanePolicy(1)
				policy.owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true }
				policy.prompt = { skill = "lane", never = "push to trunk.", headers = { "Shards" } }
				local function refusal(action: string, file: string): string
					local ok, problem = pcall(Queue.run, policy, action, repo, trees, deps, file, nil)
					expect(ok):toBe(false)
					return tostring(problem)
				end
				fs.writeStringToFile(root .. "/queue/bare.txt", "editor: no\ncap: 10m\nWork.\n")
				expect(refusal("admit", root .. "/queue/bare.txt")):toContain("use one model: heavy, model: medium")
				fs.writeStringToFile(root .. "/queue/odd.txt", "editor: no\ncap: 10m\nmodel: huge\nWork.\n")
				expect(refusal("admit", root .. "/queue/odd.txt")):toContain("use one model")
				fs.writeStringToFile(
					root .. "/doing/job.txt",
					"editor: no\ncap: 10m\nmodel: medium\nShards: home\nWork.\n"
				)
				Queue.run(policy, "prompt", repo, trees, deps, "job")
				local lines = printed[1]:split("\n")
				expect(lines[1]):toBe("model: mid, effort: high")
				expect(printed[1]):toContain("Load and follow the `lane` skill.")
				expect(printed[1]):toContain("Installed package skills: drawing-design.")
				expect(printed[1]):toContain("Brief: " .. root .. "/doing/job.txt (read all of it; cap 10m).")
				expect(printed[1]):toContain("Work only in " .. trees .. "/job on branch work/job.")
				expect(printed[1]):toContain("Headless: use no editor.")
				fs.writeStringToFile(
					root .. "/doing/deep.txt",
					"editor: no\ncap: 10m\nmodel: medium\neffort: xhigh\nShards: home\nWork.\n"
				)
				Queue.run(policy, "prompt", repo, trees, deps, "deep")
				expect(printed[#printed]:split("\n")[1]):toBe("model: mid, effort: xhigh")
				fs.writeStringToFile(
					root .. "/queue/twice.txt",
					"editor: no\ncap: 10m\nmodel: light\neffort: low\neffort: high\nWork.\n"
				)
				expect(refusal("admit", root .. "/queue/twice.txt")):toContain("use one effort")
				expect(printed[1]):toContain("Shards: home")
				expect(printed[1]):toContain("Never: push to trunk.")
				expect(printed[1]):toContain("Write the report to " .. root .. "/reports/job.txt")
				expect(printed[1]):toContain(
					"a Verdict: line holding exactly one of the words ready, blocked or finding"
				)
				expect(refusal("prompt", "unclaimed")):toContain("is not claimed")
			end
		)
		inDirectory(
			"claims a lane under the lock, runs its setup after releasing it and lands while a claim holds it",
			"lane-claim",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				fs.createDirectory(root .. "/doing", { makeParents = true })
				fs.writeStringToFile(root .. "/queue/job.txt", "editor: no\ncap: 10m\nmodel: medium\nWork.\n")
				local commands: { string } = {}
				local printed: { string } = {}
				local duringSetup: { string } = {}
				local landed: { string } = {}
				local deps = laneHost("h", "s", printed)
				deps.land = function(_, entries: { LandQueue.Request })
					table.insert(landed, entries[1].name)
					return "LANDED " .. entries[1].name .. " abc123"
				end
				deps.run = function(argv: { string }, cwd: string): string
					table.insert(commands, table.concat(argv, " ") .. " @ " .. cwd)
					if argv[1] == "git" then
						fs.createDirectory(argv[#argv - 1], { makeParents = true })
					else
						local name = assert(cwd:match("([^/]+)$"))
						table.insert(
							duringSetup,
							("lock=%s marker=%s printed=%d"):format(
								tostring(fs.exists(root .. "/tick.lock")),
								tostring(fs.exists(root .. "/doing/" .. name .. ".txt")),
								#printed
							)
						)
						assert(name ~= "broken", "setup exited 1")
					end
					return ""
				end
				local policy = lanePolicy(1)
				policy.owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true }
				policy.worktreeCommand = function(argv: { string }): { string }
					return { argv[1], "-c", "lfs.fetchexclude=helper-notes/**", table.unpack(argv, 2) }
				end
				policy.setup = { "lute", "lute/tools/worker-setup.luau" }
				policy.prompt = { skill = "lane", never = "push to trunk.", neverAddition = "Run no non-Luau scripts." }
				Queue.run(policy, "claim", repo, trees, deps, "job")
				expect(commands[1]):toBe(
					"git -c lfs.fetchexclude=helper-notes/** worktree add -b work/job -- "
						.. trees
						.. "/job trunk @ "
						.. repo
				)
				expect(commands[2]):toBe("lute lute/tools/worker-setup.luau @ " .. trees .. "/job")
				expect(duringSetup[1]):toBe("lock=false marker=true printed=0")
				expect(printed[#printed]):toBe("CLAIMED job")
				expect(fs.exists(root .. "/doing/job.txt")):toBe(true)
				expect(fs.exists(root .. "/queue/job.txt")):toBe(false)
				fs.writeStringToFile(root .. "/queue/broken.txt", "editor: no\ncap: 10m\nmodel: medium\nWork.\n")
				local set, failure = pcall(Queue.run, policy, "claim", repo, trees, deps, "broken", nil)
				expect(set):toBe(false)
				expect(tostring(failure)):toContain("claimed broken, but setup failed in " .. trees .. "/broken")
				expect(tostring(failure)):toContain("rerun lute lute/tools/worker-setup.luau there")
				expect(fs.exists(root .. "/doing/broken.txt")):toBe(true)
				expect(fs.exists(root .. "/tick.lock")):toBe(false)
				LandQueue.enqueue(root .. "/land-queue", "ready")
				fs.createDirectory(root .. "/tick.lock")
				local ticked, busy = pcall(Queue.run, policy, "tick", repo, trees, deps, nil, nil)
				expect(ticked):toBe(false)
				expect(tostring(busy)):toContain("so this tick only started queued landings")
				expect(landed):toEqual({ "ready" })
				expect(printed[#printed]):toContain("LANDED ready abc123")
				fs.removeDirectory(root .. "/tick.lock")
				fs.writeStringToFile(root .. "/queue/again.txt", "editor: no\ncap: 10m\nmodel: medium\nWork.\n")
				fs.createDirectory(trees .. "/again", { makeParents = true })
				local ok, problem = pcall(Queue.run, policy, "claim", repo, trees, deps, "again", nil)
				expect(ok):toBe(false)
				expect(tostring(problem)):toContain("native claim unavailable: again")
				expect(fs.exists(root .. "/queue/again.txt")):toBe(true)
				Queue.run(policy, "prompt", repo, trees, deps, "job")
				expect(printed[#printed]):toContain("Never: push to trunk. Run no non-Luau scripts.")
				expect(printed[#printed]):toContain("exactly one each of the Commits:")
			end
		)
	end)
end)
