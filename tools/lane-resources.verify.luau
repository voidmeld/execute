--!strict
local Double = require("./test-double")
local fs = require("@std/fs")
local spec = require("./spec")
local Queue = require("./lib/lane-operations")
local LandQueue = require("./lib/land-queue")
local process = require("@std/process")
local Fixtures = require("./test-fixtures")
local Lanes = require("./test-lanes")
return spec(function(it, expect, describe, inDirectory)
	describe("configured lane operations", function()
		inDirectory(
			"refuses unchecked briefs, reports stalls and protects live resources from other callers",
			"lane-guards",
			function(repo)
				local lane = Lanes.open(repo, 1)
				local deps, policy, trees = lane.deps, lane.policy, lane.trees
				local signals: { string } = {}
				Lanes.directories(trees .. "/busy", trees .. "/done")
				for pid = 4, 8 do
					lane.live[pid] = tostring(pid)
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
					lane.live[id] = nil
					return true
				end
				deps.modified = function(path: string)
					return if path:find("/old.txt", 1, true) then 1000 else 4900
				end
				deps.behind = function(_, revision)
					return if revision == "abcdef1" then 3 elseif revision == "abcdef2" then 99 else nil
				end
				policy.owners = { roots = {}, orphanAge = 1800, markers = "doing" }
				policy.premise = { behind = 10 }
				policy.stall = { waiting = 3600, resource = 600 }
				local old = lane.brief("old", { extra = "verified: abcdef1\n" })
				local missing = lane.brief("missing")
				lane.brief("stale", { extra = "verified: abcdef2\n" })
				lane.brief("unknown", { extra = "verified: fffffff\n" })
				lane.brief("fresh", { extra = "verified: abcdef1\n" })
				lane.put("doing/busy.txt", "editor: yes\nverified: abcdef2\n")
				lane.put("doing/blind.txt", "editor: yes\n")
				local output = lane.show("tick")
				Fixtures.expectContains(
					output,
					"INVALID missing.txt: name the commit",
					"INVALID stale.txt: verified commit abcdef2 is 99 commits behind trunk",
					"INVALID unknown.txt: verified commit fffffff is not on trunk",
					"INVALID doing/blind.txt: name the commit",
					"STALLED old waited 4000s",
					"STALLED editor PID 7 has had no open document for 900s"
				)
				expect(output:find("busy.txt", 1, true)):toBeNil()
				expect(output:find("STALLED fresh", 1, true)):toBeNil()
				lane.run("admit", old)
				local caller = repo
				deps.realpath = function(directory)
					return if directory == "." then caller else directory
				end
				expect(lane.refused("admit", missing)):toContain("name the commit")
				expect(lane.refused("close", "4")):toContain("belongs to helped, which has not finished")
				expect(lane.refused("close", "5")):toContain("belongs to busy, which has not finished")
				caller = trees .. "/busy-peer"
				expect(lane.refused("close", "5")):toContain("belongs to busy, which has not finished")
				expect(lane.refused("close", "7")):toContain("no open document in a lane worktree")
				expect(lane.refused("close", "8")):toContain("no open document in a lane worktree")
				expect(lane.refused("close", "9")):toContain("is not one of the editor processes")
				expect(signals):toEqual({})
				lane.run("close", "6")
				expect(signals):toEqual({ "TERM 6" })
				caller = trees .. "/busy/nested"
				lane.run("close", "5")
				expect(signals):toEqual({ "TERM 6", "TERM 5" })
				deps.withExternalClose = function(resource: Queue.ResourceProcess, close: () -> string?): string?
					return if resource.pid == 7 then close() else "reserved"
				end
				expect(lane.refused("close", "8")):toContain("reserved")
				lane.run("close", "7")
				expect(signals):toEqual({ "TERM 6", "TERM 5", "TERM 7" })
				policy.premise = nil
				lane.run("admit", missing)
			end
		)
		inDirectory(
			"holds or resumes a queued brief whose worktree already exists without stopping the tick",
			"lane-retained",
			function(repo)
				local lane = Lanes.open(repo, 1, true)
				local inputs: { [string]: string } = {}
				Lanes.directories(lane.trees .. "/kept", lane.trees .. "/stale", lane.trees .. "/done")
				for _, name in { "fresh", "kept", "stale", "done", "gone" } do
					lane.brief(name)
				end
				lane.put("reports/done.txt", "Done.\n")
				lane.put("reports/gone.txt", "Done.\n")
				lane.clock.now = 1000
				lane.deps.secondary = Lanes.harness("extra")
				lane.launch(function(name, argv)
					inputs[name] = argv[5]
					return name
				end)
				lane.deps.ahead = function(_, branch, trunk)
					assert(trunk == "trunk")
					return if branch == "work/kept" then 2 else 0
				end
				local output = lane.show("tick")
				expect(lane.starts):toEqual({ "kept", "fresh" })
				Fixtures.expectContains(
					fs.readFileToString(inputs.kept),
					"Continue from the commits",
					os.date("!%Y-%m-%d %H:%M:%S UTC", 1600)
				)
				Fixtures.expectContains(
					output,
					"HELD stale: worktree already exists with no lane commits",
					"HELD done: queued brief already has a report",
					"HELD gone: queued brief already has a report"
				)
				lane.tick()
				expect(lane.starts):toEqual({ "kept", "fresh" })
				expect(lane.show("status")):toContain("stale\theld\t")
			end
		)
		inDirectory(
			"resumes a claimed lane without a report after a host restart in place with its original cap",
			"lane-restart",
			function(repo)
				local lane = Lanes.open(repo, 2, true)
				local clock, deps, trees = lane.clock, lane.deps, lane.trees
				Lanes.directories(trees .. "/dead", trees .. "/reported", trees .. "/watched")
				local function before(file: string)
					assert(process.run({ "touch", "-t", "202001010000", file }).ok)
				end
				local function claimed(name: string, model: string)
					before(lane.put("doing/" .. name .. ".txt", Lanes.brief({ cap = "20m", model = model })))
				end
				claimed("dead", "light")
				claimed("reported", "heavy")
				claimed("watched", "heavy")
				claimed("unplaced", "heavy")
				lane.put("reports/reported.txt", "Done.\n")
				before(lane.brief("late", { cap = "20m" }))
				clock.now = 1700000000
				deps.bootTime = Double.returns(1600000000)
				deps.modified = function(path: string)
					local ok, metadata = pcall(fs.metadata, path)
					return if ok then math.floor(metadata.modified:toSeconds()) else nil
				end
				deps.helpers = function(): { [string]: boolean }
					return { watched = false }
				end
				deps.secondary = Lanes.harness("extra")
				lane.launch(function(name, argv)
					return name .. "/" .. argv[#argv]
				end)
				lane.policy.owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true }
				lane.run("claim", "late")
				expect(lane.show("tick")):toContain("RESUMING dead")
				expect(lane.starts):toEqual({ "dead/s" })
				expect(lane.has("doing/dead.txt")):toBe(false)
				for _, name in { "reported", "watched", "unplaced", "late" } do
					expect(lane.has("doing/" .. name .. ".txt")):toBe(true)
				end
				Fixtures.expectContains(
					lane.read("reports/dead.resume"),
					"Continue from the commits",
					os.date("!%Y-%m-%d %H:%M:%S UTC", clock.now + 1200)
				)
				clock.now += 60
				lane.tick()
				expect(lane.starts):toEqual({ "dead/s" })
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
				Lanes.installSkill(repo)
				local lane = Lanes.open(repo, 1)
				local root, policy, printed = lane.root, lane.policy, lane.printed
				lane.deps.primary.efforts = { medium = "high" }
				policy.owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true }
				policy.prompt = { skill = "lane", never = "push to trunk.", headers = { "Shards" } }
				local bare = lane.put("queue/bare.txt", "editor: no\ncap: 10m\nWork.\n")
				expect(lane.refused("admit", bare)):toContain("use one model: heavy, model: medium")
				expect(lane.refused("admit", lane.brief("odd", { model = "huge" }))):toContain("use one model")
				lane.put("doing/job.txt", Lanes.brief({ model = "medium", extra = "Shards: home\n" }))
				lane.run("prompt", "job")
				expect(printed[1]:split("\n")[1]):toBe("model: mid, effort: high")
				lane.put("doing/deep.txt", Lanes.brief({ model = "medium", extra = "effort: xhigh\nShards: home\n" }))
				lane.run("prompt", "deep")
				expect(printed[#printed]:split("\n")[1]):toBe("model: mid, effort: xhigh")
				local twice = lane.brief("twice", { model = "light", extra = "effort: low\neffort: high\n" })
				expect(lane.refused("admit", twice)):toContain("use one effort")
				Fixtures.expectContains(
					printed[1],
					"Load and follow the `lane` skill.",
					"Installed package skills: drawing-design.",
					"Brief: " .. root .. "/doing/job.txt (read all of it; cap 10m).",
					"Work only in " .. lane.trees .. "/job on branch work/job.",
					"Headless: use no editor.",
					"Shards: home",
					"Never: push to trunk.",
					"Write the report to " .. root .. "/reports/job.txt",
					"a Verdict: line holding exactly one of the words ready, blocked or finding"
				)
				expect(lane.refused("prompt", "unclaimed")):toContain("is not claimed")
			end
		)
		inDirectory(
			"claims a lane under the lock, runs its setup after releasing it and lands while a claim holds it",
			"lane-claim",
			function(repo)
				local lane = Lanes.open(repo, 1)
				local deps, policy, printed, root, trees = lane.deps, lane.policy, lane.printed, lane.root, lane.trees
				lane.brief("job", { model = "medium" })
				local commands: { string } = {}
				local duringSetup: { string } = {}
				local landed: { string } = {}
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
								tostring(lane.has("tick.lock")),
								tostring(lane.has("doing/" .. name .. ".txt")),
								#printed
							)
						)
						assert(name ~= "broken", "setup exited 1")
					end
					return ""
				end
				policy.owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true }
				policy.worktreeCommand = function(argv: { string }): { string }
					return { argv[1], "-c", "lfs.fetchexclude=helper-notes/**", table.unpack(argv, 2) }
				end
				policy.setup = { "lute", "lute/tools/worker-setup.luau" }
				policy.prompt = { skill = "lane", never = "push to trunk.", neverAddition = "Run no non-Luau scripts." }
				lane.run("claim", "job")
				expect(commands[1]):toBe(
					"git -c lfs.fetchexclude=helper-notes/** worktree add -b work/job -- "
						.. trees
						.. "/job trunk @ "
						.. repo
				)
				expect(commands[2]):toBe("lute lute/tools/worker-setup.luau @ " .. trees .. "/job")
				expect(duringSetup[1]):toBe("lock=false marker=true printed=0")
				expect(printed[#printed]):toBe("CLAIMED job")
				expect(lane.has("doing/job.txt")):toBe(true)
				expect(lane.has("queue/job.txt")):toBe(false)
				lane.brief("broken", { model = "medium" })
				Fixtures.expectContains(
					lane.refused("claim", "broken"),
					"claimed broken, but setup failed in " .. trees .. "/broken",
					"rerun lute lute/tools/worker-setup.luau there"
				)
				expect(lane.has("doing/broken.txt")):toBe(true)
				expect(lane.has("tick.lock")):toBe(false)
				LandQueue.enqueue(root .. "/land-queue", "ready")
				fs.createDirectory(root .. "/tick.lock")
				expect(lane.refused("tick")):toContain("so this tick only started queued landings")
				expect(landed):toEqual({ "ready" })
				expect(printed[#printed]):toContain("LANDED ready abc123")
				fs.removeDirectory(root .. "/tick.lock")
				lane.brief("again", { model = "medium" })
				Lanes.directories(trees .. "/again")
				expect(lane.refused("claim", "again")):toContain("native claim unavailable: again")
				expect(lane.has("queue/again.txt")):toBe(true)
				lane.run("prompt", "job")
				expect(printed[#printed]):toContain("Never: push to trunk. Run no non-Luau scripts.")
				expect(printed[#printed]):toContain("exactly one each of the Commits:")
			end
		)
	end)
end)
