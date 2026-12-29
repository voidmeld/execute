--!strict
local Double = require("./test-double")
local fs = require("@std/fs")
local spec = require("./spec")
local Queue = require("./lib/lane-operations")
local LandQueue = require("./lib/land-queue")
local quota = require("./lib/lane-quota")
local verdict = require("./lib/release-verdict")
local Fixtures = require("./test-fixtures")
local lanePolicy = Fixtures.lanePolicy
local laneHost = Fixtures.laneWorld
local extraHarness = Fixtures.extraHarness
return spec(function(it, expect, describe, inDirectory)
	describe("configured lane operations", function()
		local function scheduler(repo: string)
			local root = repo .. "/ops"
			fs.createDirectory(root .. "/queue", { makeParents = true })
			local starts: { string } = {}
			local printed: { string } = {}
			local deps = laneHost("m", "s", printed, true)
			deps.now = Double.returns(100)
			deps.identity = Double.returns("live")
			deps.secondary = extraHarness()
			deps.run = function(argv: { string }, cwd: string)
				if argv[1] == "git" then
					fs.createDirectory(argv[#argv - 1], { makeParents = true })
					return ""
				end
				table.insert(starts, assert(cwd:match("([^/]+)$")))
				return tostring(#starts + 1)
			end
			local policy = lanePolicy(2)
			policy.checkBrief = function(body: string)
				return if body:find("Shards: nope", 1, true) then "unknown shard nope" else nil
			end
			local function brief(name: string, resource: string, extra: string)
				fs.writeStringToFile(
					root .. "/queue/" .. name .. ".txt",
					"editor: " .. resource .. "\ncap: 1h\nmodel: heavy\n" .. extra .. "\nWork.\n"
				)
			end
			local function run(action: string, target: string?, note: string?): string
				table.clear(printed)
				Queue.run(policy, action, repo, repo .. "/trees", deps, target, note)
				return table.concat(printed, "\n")
			end
			return {
				root = root,
				starts = starts,
				printed = printed,
				deps = deps,
				policy = policy,
				brief = brief,
				run = run,
			}
		end
		inDirectory(
			"holds fresh starts for unread and unresolved reports and warns at admission except for urgent work",
			"finish-first",
			function(repo)
				local f = scheduler(repo)
				local reports = require("./lib/lane-reports")
				local store = reports.store(f.root)
				local age = 900
				f.deps.modified = function()
					return 100 - age
				end
				f.brief("a", "no", "")
				f.brief("fix", "yes", "Production fix: restore access")
				f.brief("ship", "no", "blocks: ship")
				fs.createDirectory(f.root .. "/reports")
				fs.writeStringToFile(f.root .. "/reports/z.txt", "Ready")
				fs.writeStringToFile(f.root .. "/reports/z.1.txt", "Archived")
				local file = f.root .. "/queue/a.txt"
				expect(f.run("admit", file)):toBe("")
				age += 1
				expect(f.run("status"):sub(1, 23)):toBe("BLOCKED z\tunread report")
				expect(f.run("admit", file)):toContain("WARN a held by z")
				expect(f.run("admit", f.root .. "/queue/fix.txt")):toBe("")
				expect(f.run("tick")):toContain("HELD a: z")
				expect(f.starts):toEqual({ "fix", "ship" })
				expect(f.run("read", "z")):toBe("Ready")
				expect(f.run("admit", file)):toBe("")
				age = 14401
				expect(f.run("tick")):toContain("enqueue or continue z")
				f.policy.unresolvedSeconds = age
				expect(f.run("admit", file)):toBe("")
				fs.writeStringToFile(f.root .. "/reports/z.txt", "Changed")
				expect(f.run("admit", file)):toContain("unread report")
				reports.acknowledge(store, "z")
				f.policy.unresolvedSeconds = 60
				LandQueue.enqueue(f.root .. "/land-queue", "z")
				expect(f.run("admit", file)):toBe("")
			end
		)
		inDirectory(
			"offers a total slot to a headless continuation before an equal or lower ranked resource brief",
			"continuation-order",
			function(repo)
				local f = scheduler(repo)
				f.policy.helperSlots = Double.returns(1)
				f.brief("a", "yes", "rank: 2")
				f.brief("b", "yes", "rank: 3")
				f.brief("z", "no", "rank: 2\neffort: high")
				fs.createDirectory(repo .. "/trees/z", { makeParents = true })
				fs.writeStringToFile(f.root .. "/runs.tsv", "z\tno\t3600\t1\t-\t-\treported\textra\tcontinue\n")
				f.run("tick")
				expect(f.starts):toEqual({ "z" })
			end
		)
		inDirectory(
			"holds dispatch during busy landings and releases and spaces starts across ticks",
			"busy-seat",
			function(repo)
				local f = scheduler(repo)
				local clock, load, releasing = 100, 13, true
				f.deps.now = function()
					return clock
				end
				f.deps.load = function()
					return { average = load, cores = 12 }
				end
				f.deps.releaseRunning = function()
					return releasing
				end
				f.policy.startInterval = 30
				f.brief("a", "no", "")
				f.brief("b", "yes", "")
				f.brief("c", "no", "")
				expect(f.run("tick")):toContain("release running, load 13.00")
				releasing = false
				f.deps.land = Double.returns(99)
				LandQueue.enqueue(f.root .. "/land-queue", "landing")
				expect(f.run("tick")):toContain("landing running, load 13.00")
				expect(#f.starts):toBe(0)
				load = 12
				f.run("tick")
				expect(f.starts):toEqual({ "a" })
				clock += 29
				expect(f.run("tick")):toContain("helper start interval")
				load = 20
				f.policy.landingFirst = false
				clock += 1
				f.run("tick")
				expect(f.starts):toEqual({ "a", "b" })
			end
		)
		inDirectory(
			"shows five queue to landing times and warns only on the latest slow landing",
			"landing-delay",
			function(repo)
				local f = scheduler(repo)
				local dir = f.root .. "/land-queue"
				for i = 1, 7 do
					local name = "work" .. i
					LandQueue.enqueue(dir, name, nil, function()
						return 1
					end)
					LandQueue.drain(
						dir,
						repo,
						function()
							return "LANDED " .. name .. " abc"
						end,
						function() end,
						nil,
						nil,
						nil,
						nil,
						nil,
						nil,
						function()
							return if i == 6 then 3661 else 3601
						end
					)
					local status = f.run("status")
					expect(status:find("fix landing first", 1, true) ~= nil):toBe(i == 6)
					if i == 6 then
						expect(status):toContain("work6 queued to landed: 61.0 min")
						expect(#LandQueue.recent(dir)):toBe(5)
						expect(status:find("work1")):toBeNil()
					end
				end
			end
		)
		inDirectory(
			"blocks for new reports, exits, continuation completions and landing or release results with a deadline",
			"blocking",
			function(repo)
				local f = scheduler(repo)
				local root = f.root
				for _, dir in { "land-queue", "reports", "release" } do
					fs.createDirectory(root .. "/" .. dir)
				end
				fs.writeStringToFile(root .. "/reports/old.txt", "old")
				fs.writeStringToFile(root .. "/land-queue/results", "old result\n")
				local clock = 0
				f.deps.now = function()
					return clock
				end
				local action, target, note = Queue.action({ "lanes", "wait", "--block", "--timeout", "3" })
				local function wait(write: () -> ()): string
					f.deps.wait = function(seconds: number)
						clock += seconds
						write()
					end
					return f.run(action, target, note)
				end
				expect(wait(function() end)):toBe("")
				expect(clock):toBe(3)
				fs.writeStringToFile(root .. "/runs.tsv", "gone\tno\t60\t1\t41\tlive\trunning\textra\n")
				local identity = "live"
				f.deps.identity = function()
					return identity
				end
				expect(wait(function()
					identity = "different owner"
				end)):toBe("gone\texited without a report")
				local function event(path: string, body: string): string
					return wait(function()
						fs.writeStringToFile(root .. "/" .. path, body)
					end)
				end
				expect(event("reports/new.txt", "ready")):toBe("reports/new.txt\tready")
				expect(event("runs.tsv", "dead\tno\t60\t1\t-\t-\texited without a report\textra\n")):toBe(
					"dead\texited without a report"
				)
				expect(event("runs.tsv", "work\tno\t60\t1\t-\t-\treported\textra\tcontinue\n")):toBe("")
				expect(event("reports/work.txt", "done")):toBe("reports/work.txt\tdone")
				expect(event("land-queue/results", "old result\nLANDED a\nFAIL b\n")):toBe(
					"land-queue/results\tLANDED a\nland-queue/results\tFAIL b"
				)
				expect(event("release/releases", "STARTED abc\n")):toBe("")
				expect(event("release/releases", "STARTED abc\nRELEASED abc\n")):toBe("release/releases\tRELEASED abc")
				expect(fs.exists(root .. "/wait-snapshot.json")):toBe(false)
			end
		)
		it("reads the one minute host load and skips unavailable samples", function()
			local Load = require("./lib/host-load")
			local function sample(value: string)
				return Load.probe(function(argv)
					local stdout = if argv[1] == "getconf" then "12\n" else value
					return { ok = true, stdout = stdout, stderr = "", exitcode = 0 }
				end)()
			end
			expect(Load.high(sample("up 2 days, load averages: 13.80 9.12 3.18"))):toBe(true)
			expect(Load.high(sample("load average: 10.80, 17.20, 22.08"))):toBe(false)
			expect(sample("unknown")):toBeNil()
		end)
		inDirectory("paces delegated launches one minute apart by default", "default-spacing", function(repo)
			local f = scheduler(repo)
			f.policy.startInterval = nil
			f.brief("a", "no", "")
			f.brief("b", "no", "")
			f.run("tick")
			expect(f.starts):toEqual({ "a" })
			f.deps.now = Double.returns(159)
			f.run("tick")
			expect(#f.starts):toBe(1)
			f.deps.now = Double.returns(160)
			f.run("tick")
			expect(f.starts):toEqual({ "a", "b" })
		end)
		inDirectory("starts ranked judge findings ahead of other held briefs", "lane-ranks", function(repo)
			local f = scheduler(repo)
			local root, starts, printed, deps, policy = f.root, f.starts, f.printed, f.deps, f.policy
			local headers: { [string]: string } =
				{ a = "", b = "rank: 2\n", c = "rank: 1\n", d = "rank: 0\n", g = "Shards: nope\n" }
			for name, header in headers do
				fs.writeStringToFile(
					root .. "/queue/" .. name .. ".txt",
					"editor: yes\ncap: 1h\nmodel: heavy\n" .. header .. "Work.\n"
				)
			end
			policy.memory = { minimumBytes = 4, maximumSwap = 0.7 }
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(#starts):toBe(0)
			expect(table.concat(printed, "\n")):toContain("host memory unknown")
			local sample: Queue.Memory = { availableBytes = 8, swapFraction = 0.71 }
			deps.memory = function(): Queue.Memory?
				return sample
			end
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(#starts):toBe(0)
			expect(table.concat(printed, "\n")):toContain("swap 71.0%")
			sample.swapFraction = 0.7
			sample.availableBytes = 3
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(#starts):toBe(0)
			expect(table.concat(printed, "\n")):toContain("available memory 3 bytes below 4")
			policy.resourceKeys = function(body: string): { string }
				return { if body:find("rank: 2", 1, true) then "second" else "first" }
			end
			local owners: { [string]: string } = { first = "session", second = "session" }
			policy.owners = { roots = {}, markers = "doing", nativeClaims = true, orphanAge = 3600 }
			deps.resourceInventory = function(): ({ [string]: boolean }, { [string]: string })
				return { first = true, second = true }, owners
			end
			sample.availableBytes = 4
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(#starts):toBe(0)
			expect(table.concat(printed, "\n")):toContain("HELD c: first held by session")
			table.clear(owners)
			Queue.run(policy, "mode", repo, repo .. "/trees", deps)
			expect(printed[#printed]):toBe("delegated")
			policy.defaultMode = "hands"
			Queue.run(policy, "mode", repo, repo .. "/trees", deps)
			expect(printed[#printed]):toBe("hands")
			expect(Queue.dispatchMode(root, "solo")):toBe("solo")
			expect(pcall(Queue.dispatchMode, root, "alone")):toBe(false)
			Queue.run(policy, "mode", repo, repo .. "/trees", deps, "solo")
			expect(Queue.dispatchMode(root, "delegated")):toBe("solo")
			policy.defaultMode = nil
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(#starts):toBe(0)
			expect(table.concat(printed, "\n")):toContain("claim directly")
			Queue.run(policy, "claim", repo, repo .. "/trees", deps, "a")
			expect(fs.exists(root .. "/doing/a.txt")):toBe(true)
			Queue.run(policy, "mode", repo, repo .. "/trees", deps, "hands")
			expect(printed[#printed]):toBe("hands")
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(#starts):toBe(0)
			Queue.run(policy, "mode", repo, repo .. "/trees", deps, "delegated")
			expect(fs.exists(root .. "/doing/a.txt")):toBe(true)
			expect(pcall(Queue.run, policy, "claim", repo, repo .. "/trees", deps, "c", nil)):toBe(false)
			expect(fs.exists(root .. "/queue/c.txt")):toBe(true)
			fs.move(root .. "/doing/a.txt", root .. "/queue/a.txt")
			fs.writeStringToFile(root .. "/queue/e.txt", "editor: no\ncap: 1h\nmodel: heavy\nWork.\n")
			policy.helperSlots = Double.returns(2)
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(starts):toEqual({ "c", "b" })
			expect(table.concat(printed, "\n")):toContain("HELD a: first held by c")
			expect(table.concat(printed, "\n")):toContain("HELD e: total helper cap (2)")
			expect(table.concat(printed, "\n")):toContain("INVALID d.txt: use one rank")
			expect(table.concat(printed, "\n")):toContain("INVALID g.txt: unknown shard nope")
			local light: { [string]: string } = { e = "", f = "rank: 1\n" }
			for name, rank in light do
				fs.writeStringToFile(
					root .. "/queue/" .. name .. ".txt",
					"editor: no\ncap: 1h\nmodel: heavy\n" .. rank .. "Work.\n"
				)
			end
			policy.lightSlots = Double.returns(1)
			policy.helperSlots = nil
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(starts):toEqual({ "c", "b", "f" })
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(starts):toEqual({ "c", "b", "f" })
			policy.lightSlots = nil
			policy.helperSlots = Double.returns(2)
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(starts):toEqual({ "c", "b", "f" })
			expect(table.concat(printed, "\n")):toContain("HELD e: total helper cap (2)")
			policy.helperSlots = Double.returns(4)
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(starts):toEqual({ "c", "b", "f", "e" })
			fs.writeStringToFile(root .. "/reports/b.txt", "ready")
			local live = true
			local now = 100
			deps.now = function()
				return now
			end
			deps.identity = function(pid)
				return if pid == 3 and not live then nil else "live"
			end
			deps.cpuTime = Double.returns("0:01")
			deps.signal = function(pid, signal)
				assert(pid == 3 and signal == "TERM")
				live = false
				return true
			end
			policy.reportedIdleSeconds = 300
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			now += 299
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(live):toBe(true)
			now += 1
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(live):toBe(false)
			deps.hygiene = function(_, active)
				expect(active("b")):toBe(true)
			end
			fs.removeDirectory(repo .. "/trees/b")
			Queue.run(policy, "tick", repo, repo .. "/trees", deps)
			expect(table.concat(printed, "\n")):toContain("HELD b: queued brief has a report but no worktree")
			expect(table.concat(printed, "\n")):toContain("HELD b: brief remains in queue")
		end)
		it("accepts only a finished release verdict bound to the released version with every required check", function()
			local release = { target = "site", version = "7", commit = "abc" }
			local passing = {
				state = "done",
				ok = true,
				target = "site",
				version = "7",
				commit = "abc",
				checks = { { name = "login", ok = true, detail = "" } },
			}
			expect(verdict(release, passing, { "login" })):toBe(nil)
			expect(verdict(release, nil, {})):toBe("verdict_invalid")
			expect(verdict(release, passing, { "checkout" })):toBe("verdict_check_missing:checkout")
			local stale = table.clone(passing)
			stale.version = "6"
			expect(verdict(release, stale, {})):toBe("verdict_unbound")
			local running = table.clone(passing)
			running.state = "running"
			expect(verdict(release, running, {})):toBe("verdict_running")
			local failed = table.clone(passing)
			failed.checks = { { name = "login", ok = false, detail = "timeout" } }
			expect(verdict(release, failed, {})):toBe("verdict_failed:login:timeout")
		end)
		it("keeps a reset printed for the current local minute on the same day", function()
			local reset = 1795788000
			local detect = quota({ "^capacity reached" }, {}, 3600)
			local diagnostic = "capacity reached. Try again at " .. os.date("%I:%M %p", reset)
			expect(detect(diagnostic, reset + 29)):toBe(reset)
		end)
	end)
end)
