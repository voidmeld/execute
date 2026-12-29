--!strict
local Double = require("./test-double")
local fs = require("@std/fs")
local spec = require("./spec")
local Queue = require("./lib/lane-operations")
local LandQueue = require("./lib/land-queue")
local quota = require("./lib/lane-quota")
local verdict = require("./lib/release-verdict")
local Fixtures = require("./test-fixtures")
local Lanes = require("./test-lanes")
return spec(function(it, expect, describe, inDirectory)
	describe("configured lane operations", function()
		local function scheduler(repo: string): Lanes.Lane
			local lane = Lanes.open(repo, 2, true)
			lane.clock.now = 100
			lane.deps.identity = Double.returns("live")
			lane.deps.secondary = Lanes.harness("extra")
			lane.launch()
			lane.policy.checkBrief = function(body: string)
				return if body:find("Shards: nope", 1, true) then "unknown shard nope" else nil
			end
			return lane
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
				local file = f.brief("a")
				local urgent = f.brief("fix", { resource = "yes", extra = "Production fix: restore access\n" })
				f.brief("ship", { extra = "blocks: ship\n" })
				f.put("reports/z.txt", "Ready")
				f.put("reports/z.1.txt", "Archived")
				expect(f.show("admit", file)):toBe("")
				age += 1
				expect(f.show("status"):sub(1, 23)):toBe("BLOCKED z\tunread report")
				expect(f.show("admit", file)):toContain("WARN a held by z")
				expect(f.show("admit", urgent)):toBe("")
				expect(f.show("tick")):toContain("HELD a: z")
				expect(f.starts):toEqual({ "fix", "ship" })
				expect(f.show("read", "z")):toBe("Ready")
				expect(f.show("admit", file)):toBe("")
				age = 14401
				expect(f.show("tick")):toContain("enqueue or continue z")
				f.policy.unresolvedSeconds = age
				expect(f.show("admit", file)):toBe("")
				f.put("reports/z.txt", "Changed")
				expect(f.show("admit", file)):toContain("unread report")
				reports.acknowledge(store, "z")
				f.policy.unresolvedSeconds = 60
				LandQueue.enqueue(f.root .. "/land-queue", "z")
				expect(f.show("admit", file)):toBe("")
			end
		)
		inDirectory(
			"offers a total slot to a headless continuation before an equal or lower ranked resource brief",
			"continuation-order",
			function(repo)
				local f = scheduler(repo)
				f.policy.helperSlots = Double.returns(1)
				f.brief("a", { resource = "yes", extra = "rank: 2\n" })
				f.brief("b", { resource = "yes", extra = "rank: 3\n" })
				f.brief("z", { extra = "rank: 2\neffort: high\n" })
				Lanes.directories(f.trees .. "/z")
				f.put("runs.tsv", "z\tno\t3600\t1\t-\t-\treported\textra\tcontinue\n")
				f.tick()
				expect(f.starts):toEqual({ "z" })
			end
		)
		inDirectory(
			"holds dispatch during busy landings and releases and spaces starts across ticks",
			"busy-seat",
			function(repo)
				local f = scheduler(repo)
				local load, releasing = 13, true
				f.deps.load = function()
					return { average = load, cores = 12 }
				end
				f.deps.releaseRunning = function()
					return releasing
				end
				f.policy.startInterval = 30
				f.brief("a")
				f.brief("b", { resource = "yes" })
				f.brief("c")
				expect(f.show("tick")):toContain("release running, load 13.00")
				releasing = false
				f.deps.land = Double.returns(99)
				LandQueue.enqueue(f.root .. "/land-queue", "landing")
				expect(f.show("tick")):toContain("landing running, load 13.00")
				expect(#f.starts):toBe(0)
				load = 12
				f.tick()
				expect(f.starts):toEqual({ "a" })
				f.clock.now += 29
				expect(f.show("tick")):toContain("helper start interval")
				load = 20
				f.policy.landingFirst = false
				f.clock.now += 1
				f.tick()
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
					local status = f.show("status")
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
				f.put("reports/old.txt", "old")
				f.put("land-queue/results", "old result\n")
				f.clock.now = 0
				local action, target, note = Queue.action({ "lanes", "wait", "--block", "--timeout", "3" })
				local function wait(write: () -> ()): string
					f.deps.wait = function(seconds: number)
						f.clock.now += seconds
						write()
					end
					return f.show(action, target, note)
				end
				expect(wait(function() end)):toBe("")
				expect(f.clock.now):toBe(3)
				f.put("runs.tsv", "gone\tno\t60\t1\t41\tlive\trunning\textra\n")
				local identity = "live"
				f.deps.identity = function()
					return identity
				end
				expect(wait(function()
					identity = "different owner"
				end)):toBe("gone\texited without a report")
				local function event(path: string, body: string): string
					return wait(function()
						f.put(path, body)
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
				expect(f.has("wait-snapshot.json")):toBe(false)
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
			f.brief("a")
			f.brief("b")
			f.tick()
			expect(f.starts):toEqual({ "a" })
			f.clock.now = 159
			f.tick()
			expect(#f.starts):toBe(1)
			f.clock.now = 160
			f.tick()
			expect(f.starts):toEqual({ "a", "b" })
		end)
		inDirectory("starts ranked judge findings ahead of other held briefs", "lane-ranks", function(repo)
			local f = scheduler(repo)
			local starts, deps, policy = f.starts, f.deps, f.policy
			local headers: { [string]: string } =
				{ a = "", b = "rank: 2\n", c = "rank: 1\n", d = "rank: 0\n", g = "Shards: nope\n" }
			for name, header in headers do
				f.brief(name, { resource = "yes", cap = "1h", extra = header })
			end
			policy.memory = { minimumBytes = 4, maximumSwap = 0.7 }
			local function held(reason: string)
				expect(f.show("tick")):toContain(reason)
				expect(#starts):toBe(0)
			end
			held("host memory unknown")
			Fixtures.expectContains(f.output(), "INVALID d.txt: use one rank", "INVALID g.txt: unknown shard nope")
			local sample: Queue.Memory = { availableBytes = 8, swapFraction = 0.71 }
			deps.memory = function(): Queue.Memory?
				return sample
			end
			held("swap 71.0%")
			sample.swapFraction = 0.7
			sample.availableBytes = 3
			held("available memory 3 bytes below 4")
			policy.resourceKeys = function(body: string): { string }
				return { if body:find("rank: 2", 1, true) then "second" else "first" }
			end
			local owners: { [string]: string } = { first = "session", second = "session" }
			policy.owners = { roots = {}, markers = "doing", nativeClaims = true, orphanAge = 3600 }
			deps.resourceInventory = function(): ({ [string]: boolean }, { [string]: string })
				return { first = true, second = true }, owners
			end
			sample.availableBytes = 4
			held("HELD c: first held by session")
			table.clear(owners)
			expect(f.show("mode")):toBe("delegated")
			policy.defaultMode = "hands"
			expect(f.show("mode")):toBe("hands")
			expect(Queue.dispatchMode(f.root, "solo")):toBe("solo")
			expect(pcall(Queue.dispatchMode, f.root, "alone")):toBe(false)
			f.run("mode", "solo")
			expect(Queue.dispatchMode(f.root, "delegated")):toBe("solo")
			policy.defaultMode = nil
			held("claim directly")
			expect(f.output()):toContain("HELD a: first held by c")
			f.run("claim", "a")
			expect(f.has("doing/a.txt")):toBe(true)
			f.run("mode", "hands")
			expect(f.printed[#f.printed]):toBe("hands")
			f.tick()
			expect(#starts):toBe(0)
			f.run("mode", "delegated")
			expect(f.has("doing/a.txt")):toBe(true)
			f.refused("claim", "c")
			expect(f.has("queue/c.txt")):toBe(true)
			fs.move(f.root .. "/doing/a.txt", f.root .. "/queue/a.txt")
			f.brief("e", { cap = "1h" })
			policy.helperSlots = Double.returns(2)
			expect(f.show("tick")):toContain("HELD e: total helper cap (2)")
			expect(starts):toEqual({ "c", "b" })
			f.brief("f", { cap = "1h", extra = "rank: 1\n" })
			policy.lightSlots = Double.returns(1)
			policy.helperSlots = nil
			f.tick()
			expect(starts):toEqual({ "c", "b", "f" })
			f.tick()
			expect(starts):toEqual({ "c", "b", "f" })
			policy.lightSlots = nil
			policy.helperSlots = Double.returns(2)
			expect(f.show("tick")):toContain("HELD e: total helper cap (2)")
			expect(starts):toEqual({ "c", "b", "f" })
			policy.helperSlots = Double.returns(4)
			f.tick()
			expect(starts):toEqual({ "c", "b", "f", "e" })
			f.put("reports/b.txt", "ready")
			local live = true
			deps.identity = function(pid)
				return if pid == 12 and not live then nil else "live"
			end
			deps.cpuTime = Double.returns("0:01")
			deps.signal = function(pid, signal)
				assert(pid == 12 and signal == "TERM")
				live = false
				return true
			end
			policy.reportedIdleSeconds = 300
			f.tick()
			f.clock.now += 299
			f.tick()
			expect(live):toBe(true)
			f.clock.now += 1
			f.tick()
			expect(live):toBe(false)
			deps.hygiene = function(_, active)
				expect(active("b")):toBe(true)
			end
			fs.removeDirectory(f.trees .. "/b")
			Fixtures.expectContains(
				f.show("tick"),
				"HELD b: queued brief has a report but no worktree",
				"HELD b: brief remains in queue"
			)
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
