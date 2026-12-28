--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Batch = require("./lib/land-batch")
local Failure = require("./lib/land-failure")
local Landing = require("./lib/landing")
local Queue = require("./lib/land-queue")
local Conflicts = require("./lib/land-conflicts")
local Peers = require("./lib/lane-peers")
local LandHost = require("./lib/land-host")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("reviewed landings", function()
		test.it("updates a waiting lane's release reason before it lands alone", function()
			Temporary.run(Temporary.root(), "landing-reason", function(dir)
				local entry = Queue.enqueue(dir, "fix", "release")
				Queue.enqueue(dir, "next")
				test.expect(Queue.enqueue(dir, "fix", "fix: recover live entry")):toBe(entry)
				local published: { string } = {}
				Queue.drain(dir, dir, function(_, entries)
					test.expect(#entries):toBe(1)
					local updated, problem = pcall(Queue.enqueue, dir, "fix", "release again", nil)
					test.expect(updated):toBe(false)
					test.expect(tostring(problem)):toContain("is landing now")
					local outcome = Batch("main", entries, {
						apply = function(name, tip)
							return tip .. "+" .. name
						end,
						check = function() end,
						publish = function(_, reason)
							table.insert(published, reason or "")
							return nil
						end,
					})
					test.expect(outcome.landed):toEqual({ "fix" })
					return "LANDED fix abc"
				end, function() end)
				test.expect(published):toEqual({ "fix: recover live entry" })
				test.expect(Queue.waiting(dir)):toBe(1)
				return true
			end)
		end)
		test.it("gives named fixes separate landings ahead of held and fronted work", function()
			Temporary.run(Temporary.root(), "queue-named-fixes", function(dir)
				Queue.enqueue(dir, "held")
				Queue.hold(dir, "held")
				Queue.enqueue(dir, "front", "prefix: rename")
				Queue.front(dir, "front")
				Queue.enqueue(dir, "ordinary", "fix: ")
				Queue.enqueue(dir, "first", "Production fix: restore entry")
				Queue.enqueue(dir, "second", "FIX: restore loading")
				local batches: { string } = {}
				local function land(_: string, entries: { Queue.Request }): string
					local names, results = {}, {}
					for _, entry in entries do
						table.insert(names, entry.name)
						table.insert(results, "LANDED " .. entry.name .. " abc")
					end
					table.insert(batches, table.concat(names, " "))
					return table.concat(results, "\n")
				end
				while Queue.waiting(dir) > 0 do
					Queue.drain(dir, dir, land, function() end)
				end
				test.expect(batches):toEqual({ "first", "second", "held", "front ordinary" })
				return true
			end)
		end)
		test.it("uses the current release reason when claiming the batch", function()
			Temporary.run(Temporary.root(), "queue-edit-fix", function(dir)
				Queue.enqueue(dir, "former", "fix: restored")
				Queue.enqueue(dir, "current", "release")
				local selected: { Queue.Request } = {}
				Queue.drain(
					dir,
					dir,
					function(_, entries)
						selected = entries
						return "LANDED current abc"
					end,
					function() end,
					nil,
					nil,
					nil,
					nil,
					function(name)
						Queue.enqueue(dir, name, if name == "former" then "ordinary" else "Production fix: recover")
						return 1
					end
				)
				test.expect(selected):toEqual({ { name = "current", reason = "Production fix: recover" } })
				return true
			end)
		end)
		test.it("lands each queued snapshot as one batch and holds interrupted work for review", function()
			Temporary.run(Temporary.root(), "landing", function(dir)
				Queue.enqueue(dir, "first", "first change")
				Queue.enqueue(dir, "broken")
				Queue.enqueue(dir, "last", "last change")
				local calls: { string } = {}
				local function land(_: string, entries: { Queue.Request }): string
					local names: { string } = {}
					local lines: { string } = {}
					for _, entry in entries do
						table.insert(names, entry.name .. "/" .. (entry.reason or ""))
						table.insert(
							lines,
							if entry.name == "broken"
								then "FAIL broken: failed check"
								else "LANDED " .. entry.name .. " abc"
						)
					end
					table.insert(calls, table.concat(names, " "))
					Queue.enqueue(dir, "later")
					return table.concat(lines, "\n")
				end
				Queue.drain(dir, dir, land, function() end)
				test.expect(calls):toEqual({ "first/first change broken/ last/last change" })
				test.expect(Queue.failed(dir).broken):toBeTruthy()
				test.expect(Queue.failed(dir).last):toBeFalsy()
				test.expect(Queue.held(dir).later):toBeTruthy()
				local interrupted = Queue.enqueue(dir, "uncertain", "publish")
				fs.move(dir .. "/" .. interrupted, dir .. "/" .. interrupted:gsub("%.txt$", ".running"))
				Queue.drain(dir, dir, function(_, entries)
					test.expect(#entries):toBe(1)
					test.expect(entries[1].name):toBe("later")
					return "LANDED later def"
				end, function() end)
				test.expect(Queue.failed(dir).uncertain):toBeTruthy()
				test.expect(Queue.held(dir).later):toBeFalsy()
				return true
			end)
		end)
		test.it(
			"requeues an unchanged lane once after its landing process dies and fails a second interruption",
			function()
				Temporary.run(Temporary.root(), "restarted-landing", function(dir)
					Queue.enqueue(dir, "steady")
					Queue.enqueue(dir, "moved")
					Queue.enqueue(dir, "release", "publish")
					local tips: { [string]: string } = { steady = "aaa", moved = "bbb", release = "ccc" }
					local calls: { string } = {}
					local lines: { string } = {}
					local owner: string? = nil
					local function tick()
						Queue.drain(dir, dir, function(_, entries)
							local names: { string } = {}
							for _, entry in entries do
								table.insert(names, entry.name)
							end
							table.insert(calls, table.concat(names, " "))
							owner = "running"
							return 77
						end, function(line)
							table.insert(lines, line)
						end, function()
							return owner
						end, function(lane)
							return tips[lane]
						end)
					end
					tick()
					test.expect(calls):toEqual({ "steady moved release" })
					owner = nil
					tips.moved = "ddd"
					tick()
					test.expect(calls):toEqual({ "steady moved release", "steady" })
					test.expect(Queue.failed(dir).steady):toBeFalsy()
					test.expect(Queue.held(dir).steady):toBeTruthy()
					test.expect(Queue.failed(dir).moved):toBeTruthy()
					test.expect(Queue.failed(dir).release):toBeTruthy()
					test.expect(table.concat(lines, "\n")):toContain("REQUEUED steady")
					owner = nil
					tick()
					test.expect(calls):toEqual({ "steady moved release", "steady" })
					test.expect(Queue.failed(dir).steady):toBeTruthy()
					test.expect(lines[#lines]):toContain("FAIL steady interrupted landing twice")
					test.expect(Queue.held(dir).steady):toBeTruthy()
					return true
				end)
			end
		)
		test.it("requeues an interrupted lane whose worktree is clean after landing moved its branch", function()
			Temporary.run(Temporary.root(), "clean-interrupted-landing", function(dir)
				Queue.enqueue(dir, "rebased")
				Queue.enqueue(dir, "dirty")
				Queue.enqueue(dir, "rebasing")
				Queue.enqueue(dir, "release", "publish")
				local tips: { [string]: string } = { rebased = "aaa", dirty = "bbb", rebasing = "ccc", release = "ddd" }
				local problems: { [string]: string } = {
					dirty = "its worktree has changes",
					rebasing = "its worktree is mid-rebase or off its branch",
				}
				local calls: { string } = {}
				local lines: { string } = {}
				local owner: string? = nil
				local function tick()
					Queue.drain(
						dir,
						dir,
						function(_, entries)
							local names: { string } = {}
							for _, entry in entries do
								table.insert(names, entry.name)
							end
							table.insert(calls, table.concat(names, " "))
							owner = "running"
							return 77
						end,
						function(line)
							table.insert(lines, line)
						end,
						function()
							return owner
						end,
						function(lane)
							return tips[lane]
						end,
						nil,
						nil,
						nil,
						function(lane)
							return problems[lane]
						end
					)
				end
				tick()
				test.expect(calls):toEqual({ "rebased dirty rebasing release" })
				owner = nil
				for lane, tip in tips do
					tips[lane] = tip .. "+main"
				end
				tick()
				test.expect(calls):toEqual({ "rebased dirty rebasing release", "rebased" })
				test.expect(Queue.failed(dir).rebased):toBeFalsy()
				test.expect(table.concat(lines, "\n"))
					:toContain("REQUEUED rebased: its landing process ended with the lane's worktree clean")
				local results = fs.readFileToString(dir .. "/results")
				test.expect(results):toContain(
					"\tFAIL dirty interrupted landing and its worktree has changes. Review before enqueuing again.\n"
				)
				test.expect(results):toContain(
					"\tFAIL rebasing interrupted landing and its worktree is mid-rebase or off its branch. Review before enqueuing again.\n"
				)
				test.expect(results):toContain("\tFAIL release interrupted landing. Review before enqueuing again.\n")
				owner = nil
				tick()
				test.expect(Queue.failed(dir).rebased):toBeTruthy()
				test.expect(lines[#lines]):toContain("FAIL rebased interrupted landing twice")
				return true
			end)
		end)
		test.it("keeps one detached batch active while later entries wait for the next batch", function()
			Temporary.run(Temporary.root(), "detached-landing", function(dir)
				local first = Queue.enqueue(dir, "first", "approved")
				Queue.enqueue(dir, "second")
				local calls: { string } = {}
				local owner: string? = "original"
				local function tick()
					Queue.drain(dir, dir, function(_, entries)
						local names: { string } = {}
						for _, entry in entries do
							table.insert(names, entry.name .. "/" .. (entry.reason or ""))
						end
						table.insert(calls, table.concat(names, " "))
						owner = "running"
						return 77
					end, function() end, function()
						return owner
					end)
				end
				tick()
				Queue.enqueue(dir, "next", "next release")
				tick()
				test.expect(calls):toEqual({ "first/approved second/" })
				test.expect(Queue.held(dir).second):toBeTruthy()
				fs.writeStringToFile(
					dir .. "/" .. first:gsub("%.txt$", ".log"),
					"LANDED first abcdef\nFAIL second: check failed\n"
				)
				owner = "recycled"
				tick()
				test.expect(Queue.failed(dir).first):toBeFalsy()
				test.expect(Queue.failed(dir).second):toBeTruthy()
				test.expect(calls):toEqual({ "first/approved second/", "next/next release" })
				return true
			end)
		end)
		test.it("releases each settled lane and restacks a conflict while its batch still runs", function()
			Temporary.run(Temporary.root(), "streamed-results", function(dir)
				local first = Queue.enqueue(dir, "early")
				Queue.enqueue(dir, "conflict")
				Queue.enqueue(dir, "late")
				local owner: string? = nil
				local restacked: { string } = {}
				local logged: { string } = {}
				local startedBatches: { string } = {}
				local function tick()
					Queue.drain(
						dir,
						dir,
						function(_, entries)
							local names: { string } = {}
							for _, entry in entries do
								table.insert(names, entry.name)
							end
							table.insert(startedBatches, table.concat(names, " "))
							owner = "running"
							return 77
						end,
						function(line)
							table.insert(logged, line)
						end,
						function()
							return owner
						end,
						nil,
						function(lane)
							table.insert(restacked, lane)
						end
					)
				end
				tick()
				local log = dir .. "/" .. first:gsub("%.txt$", ".log")
				local pidFile = dir .. "/" .. first:gsub("%.txt$", ".pid")
				local conflict = "FAIL conflict: git rebase --onto abc: could not apply 1234... change\n"
				fs.writeStringToFile(
					log,
					"10:00:00Z check early\nLANDED early abc123\n" .. conflict .. "LANDED late de"
				)
				tick()
				local results = fs.readFileToString(dir .. "/results")
				test.expect(results):toContain("\tLANDED early abc123\n")
				test.expect(results)
					:toContain("\tFAIL conflict git rebase --onto abc: could not apply 1234... change\n")
				test.expect(results:find("late", 1, true)):toBe(nil)
				test.expect(restacked):toEqual({ "conflict" })
				test.expect(Queue.laneState(dir, "early").running):toBe(false)
				test.expect(Queue.laneState(dir, "conflict").running):toBe(false)
				test.expect(Queue.laneState(dir, "late").running):toBe(true)
				test.expect(Queue.inspect(dir, function()
					return owner
				end).alive):toBe(true)
				Queue.enqueue(dir, "conflict")
				test.expect(Queue.laneState(dir, "conflict").waiting):toBe(true)
				tick()
				test.expect(startedBatches):toEqual({ "early conflict late" })
				fs.writeStringToFile(
					log,
					fs.readFileToString(log) .. "f456\nLANDED early abc123\n" .. conflict .. "LANDED late def456\n"
				)
				tick()
				test.expect(Queue.laneState(dir, "late").running):toBe(false)
				test.expect(startedBatches):toEqual({ "early conflict late" })
				owner = nil
				tick()
				results = fs.readFileToString(dir .. "/results")
				test.expect(select(2, results:gsub("\n", ""))):toBe(3)
				test.expect(results):toContain("\tLANDED late def456\n")
				test.expect(restacked):toEqual({ "conflict" })
				test.expect(Queue.held(dir).early):toBeFalsy()
				test.expect(Queue.held(dir).conflict):toBeTruthy()
				test.expect(fs.exists(pidFile)):toBe(false)
				test.expect(fs.exists(log)):toBe(false)
				test.expect(startedBatches):toEqual({ "early conflict late", "conflict" })
				test.expect(#logged):toBe(3)
				return true
			end)
		end)
		test.it("bisects failures and releases each verified prefix with its own reasons", function()
			local events: { string } = {}
			local released: { string } = {}
			local function steps(conflicts: { [string]: boolean }, breaks: { [string]: boolean }): Batch.Steps
				return {
					apply = function(name, tip)
						table.insert(events, "apply " .. name)
						assert(not conflicts[name], "rebase conflict")
						return tip .. "+" .. name
					end,
					check = function(tip)
						table.insert(events, "check " .. tip)
						for name in breaks do
							assert(not tip:find("+" .. name, 1, true), "check failed")
						end
					end,
					publish = function(tip, reason)
						table.insert(events, "publish " .. tip)
						table.insert(released, reason or "")
						return nil
					end,
				}
			end
			local outcome = Batch("main", {
				{ name = "a", reason = "Fix sign-in" },
				{ name = "b" },
				{ name = "c", reason = "Skipped" },
				{ name = "d", reason = "Faster search" },
			}, steps({}, { c = true }))
			test.expect(outcome.landed):toEqual({ "a", "b", "d" })
			test.expect(outcome.failed.c):toContain("check failed")
			test.expect(outcome.tip):toBe("main+a+b+d")
			test.expect(released):toEqual({ "Fix sign-in", "Faster search" })
			test.expect(events[5]):toBe("check main+a+b+c+d")
			test.expect(outcome.failed.a):toBe(nil)
			events = {}
			local conflicted = Batch("main", { { name = "a" }, { name = "b" } }, steps({ a = true }, {}))
			test.expect(conflicted.landed):toEqual({ "b" })
			test.expect(events):toEqual({ "apply a", "apply b", "check main+b", "publish main+b" })
			local broken = steps({}, {})
			broken.publish = function(_tip: string, _reason: string?): string?
				error("Pushed main+a. release failed", 0)
				return nil
			end
			local failed = Batch("main", { { name = "a", reason = "Release" } }, broken)
			test.expect(failed.landed):toEqual({})
			test.expect(failed.failed.a):toContain("release failed")
			local held = steps({}, {})
			held.publish = function(_tip: string, _reason: string?): string?
				return "release held: stage refused"
			end
			local pushed = Batch("main", { { name = "a", reason = "Release" }, { name = "b" } }, held)
			test.expect(pushed.landed):toEqual({ "a", "b" })
			test.expect(pushed.tip):toBe("main+a+b")
			test.expect(pushed.held):toBe("release held: stage refused")
			test.expect(next(pushed.failed)):toBe(nil)
		end)
		test.it("publishes each verified prefix before the rest of the search ends", function()
			local events: { string } = {}
			local released: { string } = {}
			local steps: Batch.Steps = {
				apply = function(name, tip)
					return tip .. "+" .. name
				end,
				check = function(tip)
					table.insert(events, "check " .. tip)
					assert(not tip:find("+d", 1, true), "check failed")
				end,
				publish = function(tip, reason)
					table.insert(events, "publish " .. tip)
					table.insert(released, reason or "")
					return nil
				end,
			}
			local outcome = Batch("main", {
				{ name = "a", reason = "Superseded" },
				{ name = "b", reason = "Two" },
				{ name = "c" },
				{ name = "d", reason = "Bad" },
				{ name = "a", reason = "One" },
			}, steps)
			test.expect(outcome.landed):toEqual({ "a", "b", "c" })
			test.expect(outcome.tip):toBe("main+a+b+c")
			test.expect(released):toEqual({ "One; Two", "" })
			test.expect(events):toEqual({
				"check main+a+b+c+d",
				"check main+a+b",
				"publish main+a+b",
				"check main+a+b+c+d",
				"check main+a+b+c",
				"publish main+a+b+c",
				"check main+a+b+c+d",
			})
			local refused = steps
			refused.publish = function(tip: string, _reason: string?): string?
				if tip == "main+a" then
					error("push refused", 0)
				end
				return nil
			end
			local later = Batch("main", { { name = "a" }, { name = "b" } }, {
				apply = steps.apply,
				check = function(tip)
					assert(tip == "main+b" or tip == "main+a", "check failed")
				end,
				publish = refused.publish,
			})
			test.expect(later.failed.a):toContain("push refused")
			test.expect(later.landed):toEqual({ "b" })
		end)
		test.it("checks the lanes a failure is attributed to alone and lands the rest as one group", function()
			local events: { string } = {}
			local lines: { string } = {}
			local problem = "Shard ui failed: exit 1\n"
			for index = 1, 6 do
				problem ..= ("✗ panel case %d (1.00ms)\n"):format(index)
			end
			problem ..= "full diagnostic"
			local function steps(broken: string, blamed: { string }): Batch.Steps
				return {
					apply = function(name, tip)
						return tip .. "+" .. name
					end,
					check = function(tip, lanes, from)
						table.insert(events, ("check %s since %s"):format(table.concat(lanes, ","), from))
						if tip:find("+" .. broken, 1, true) then
							error(problem, 0)
						end
					end,
					publish = function(tip)
						table.insert(events, "publish " .. tip)
						return nil
					end,
					suspects = function(detail, lanes)
						test.expect(detail):toBe(problem)
						test.expect(lines[#lines]):toBe(
							"check problem: failed shards ui; failed cases panel case 1 | panel case 2 | panel case 3 | panel case 4 and 2 more"
						)
						table.insert(events, "attribute " .. table.concat(lanes, ","))
						return blamed
					end,
					decided = function(decision)
						table.insert(events, (if decision.failure then "FAIL " else "LANDED ") .. decision.name)
					end,
					progress = function(line)
						table.insert(lines, line)
					end,
				}
			end
			local entries: { Batch.Entry } = { { name = "a" }, { name = "b" }, { name = "c" }, { name = "d" } }
			local outcome = Batch("main", entries, steps("c", { "elsewhere", "c" }))
			test.expect(outcome.landed):toEqual({ "a", "b", "d" })
			test.expect(outcome.failed.c):toContain("Shard ui failed")
			test.expect(outcome.tips):toEqual({ a = "main+a+b+d", b = "main+a+b+d", d = "main+a+b+d" })
			test.expect(events):toEqual({
				"check a,b,c,d since main",
				"attribute a,b,c,d",
				"check c since main",
				"FAIL c",
				"check a,b,d since main",
				"publish main+a+b+d",
				"LANDED a",
				"LANDED b",
				"LANDED d",
			})
			test.expect(lines[2]):toBe("check failed for a, b, c, d; suspects c are checked alone before a, b, d")
			events = {}
			lines = {}
			local everyone = Batch("main", entries, steps("c", { "a", "b", "c", "d" }))
			test.expect(everyone.landed):toEqual({ "a", "b", "d" })
			test.expect(events[3]):toBe("check a,b since main")
			test.expect(lines[2]):toContain("no lane is attributed, so bisecting a, b then c, d")
			events = {}
			local flaked = false
			local interaction = steps("none", { "a" })
			interaction.suspects = function(_, lanes)
				table.insert(events, "attribute " .. table.concat(lanes, ","))
				return { "a" }
			end
			interaction.check = function(_tip, lanes, from)
				table.insert(events, ("check %s since %s"):format(table.concat(lanes, ","), from))
				if #lanes > 1 and not flaked then
					flaked = true
					error("Shard ui failed: exit 1", 0)
				end
			end
			local passed = Batch("main", { { name = "a" }, { name = "b" } }, interaction)
			test.expect(passed.landed):toEqual({ "a", "b" })
			test.expect(passed.tips):toEqual({ a = "main+a", b = "main+a+b" })
			test.expect(events):toEqual({
				"check a,b since main",
				"attribute a,b",
				"check a since main",
				"publish main+a",
				"LANDED a",
				"check b since main+a",
				"publish main+a+b",
				"LANDED b",
			})
		end)
		test.it("takes at most maxBatch queued entries and leaves the rest for the next batch", function()
			Temporary.run(Temporary.root(), "max-batch", function(dir)
				for _, lane in { "one", "two", "three", "four", "five" } do
					Queue.enqueue(dir, lane)
				end
				local batches: { string } = {}
				local function land(_: string, entries: { Queue.Request }): string
					local names: { string } = {}
					local lines: { string } = {}
					for _, entry in entries do
						table.insert(names, entry.name)
						table.insert(lines, "LANDED " .. entry.name .. " abc")
					end
					table.insert(batches, table.concat(names, " "))
					return table.concat(lines, "\n")
				end
				Queue.drain(dir, dir, land, function() end, nil, nil, nil, 2)
				test.expect(batches):toEqual({ "one two" })
				test.expect(Queue.held(dir).three):toBeTruthy()
				Queue.drain(dir, dir, land, function() end, nil, nil, nil, 2)
				Queue.drain(dir, dir, land, function() end, nil, nil, nil, 2)
				test.expect(batches):toEqual({ "one two", "three four", "five" })
				return true
			end)
		end)
		test.it("takes the oldest lane branches first, then a front entry, and lands a held entry alone", function()
			Temporary.run(Temporary.root(), "queue-order", function(dir)
				local batches: { string } = {}
				local function land(_: string, entries: { Queue.Request }): string
					local names: { string } = {}
					local lines: { string } = {}
					for _, entry in entries do
						table.insert(names, entry.name)
						table.insert(lines, "LANDED " .. entry.name .. " abc")
					end
					table.insert(batches, table.concat(names, " "))
					return table.concat(lines, "\n")
				end
				local born: { [string]: number } = { young = 300, old = 100, middle = 200 }
				local function age(lane: string): number?
					return born[lane]
				end
				local function drain(order: Queue.Born?)
					Queue.drain(dir, dir, land, function() end, nil, nil, nil, nil, order)
				end
				for _, lane in { "young", "old", "unknown", "middle" } do
					Queue.enqueue(dir, lane)
				end
				test.expect(Queue.waiting(dir)):toBe(4)
				drain(age)
				for _, lane in { "c", "a", "b" } do
					Queue.enqueue(dir, lane)
				end
				drain(nil)
				for _, lane in { "first", "second", "third", "fourth" } do
					Queue.enqueue(dir, lane)
				end
				test.expect(Queue.front(dir, "third"):match("^%d+%-third$")):toBeTruthy()
				drain(age)
				for _, lane in { "p", "q", "r" } do
					Queue.enqueue(dir, lane)
				end
				Queue.hold(dir, "q")
				drain(age)
				test.expect(Queue.held(dir).p):toBeTruthy()
				test.expect(Queue.waiting(dir)):toBe(2)
				drain(age)
				test.expect(batches):toEqual({
					"old middle young unknown",
					"c a b",
					"third first second fourth",
					"q",
					"p r",
				})
				local held, problem = pcall(Queue.hold, dir, "absent")
				test.expect(held):toBe(false)
				test.expect(tostring(problem)):toContain("absent is not in the landing queue")
				test.expect(Queue.waiting(dir)):toBe(0)
				for _, file in fs.listDirectory(dir) do
					test.expect(file.name:match("%.hold$") or file.name:match("%.front$")):toBeNil()
				end
				return true
			end)
		end)
		test.it("follows a detached batch through the entry it started first, not the lowest sequence", function()
			Temporary.run(Temporary.root(), "queue-order-detached", function(dir)
				Queue.enqueue(dir, "newer")
				local older = assert(Queue.enqueue(dir, "older"):match("^(.+)%.txt$"))
				local owner: string? = "running"
				local lines: { string } = {}
				local function tick()
					Queue.drain(
						dir,
						dir,
						function(_, entries)
							test.expect(entries[1].name):toBe("older")
							return 77
						end,
						function(line)
							table.insert(lines, line)
						end,
						function()
							return owner
						end,
						nil,
						nil,
						nil,
						function(lane)
							return if lane == "older" then 1 else 2
						end
					)
				end
				tick()
				test.expect(fs.readFileToString(dir .. "/" .. older .. ".pid")):toBe("77\nrunning")
				fs.writeStringToFile(dir .. "/" .. older .. ".log", "LANDED older abc\nLANDED newer def\n")
				tick()
				test.expect(table.concat(lines, "\n")):toContain("LANDED older abc")
				test.expect(table.concat(lines, "\n")):toContain("LANDED newer def")
				owner = nil
				tick()
				test.expect(Queue.held(dir).older):toBeFalsy()
				test.expect(Queue.held(dir).newer):toBeFalsy()
				test.expect(Queue.failed(dir).newer):toBeFalsy()
				return true
			end)
		end)
		test.it("records a pushed landing whose release held as landed with its one-line note", function()
			Temporary.run(Temporary.root(), "held-release", function(dir)
				Queue.enqueue(dir, "pushed", "publish")
				Queue.drain(dir, dir, function()
					return "LANDED pushed abc123 release held: ship failed: stage refused (log /logs/ship.log)  \nnoise"
				end, function() end)
				test.expect(Queue.failed(dir).pushed):toBeFalsy()
				test.expect(Queue.held(dir).pushed):toBeFalsy()
				test.expect(fs.readFileToString(dir .. "/results"))
					:toContain("\tLANDED pushed abc123 release held: ship failed: stage refused (log /logs/ship.log)\n")
				return true
			end)
		end)
		test.it("summarizes a failed release log through the host policy", function()
			Temporary.run(Temporary.root(), "release-summary", function(dir)
				local config: Landing.Config = {
					repo = dir .. "/repo",
					worktree = dir .. "/lane",
					branch = "work/lane",
					main = "main",
					remote = "origin",
					setup = { "true" },
					check = { "true" },
					release = { "publish", "reason" },
				}
				local function host(summary: string?): Peers.Commands
					return LandHost.new(
						{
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
								return dir .. "/logs/release.log"
							end,
							releaseHold = function(log)
								test.expect(log):toBe(dir .. "/logs/release.log")
								return summary
							end,
						},
						config,
						{
							run = function(argv)
								local out = if argv[2] == "branch"
									then "main"
									elseif argv[2] == "rev-parse" then "abc"
									else ""
								local code = if argv[1] == "/bin/sh" then 1 else 0
								return { ok = code == 0, exitcode = code, stdout = out, stderr = "" }
							end,
							releaseRunning = function()
								return false
							end,
							interrupted = function()
								return false
							end,
						}
					)
				end
				local ok, problem =
					pcall(host("production check refused").run, { "publish", "reason", "abc" }, config.repo, nil)
				test.expect(ok):toBeFalsy()
				test.expect(tostring(problem))
					:toBe("ship failed: production check refused (log " .. dir .. "/logs/release.log)")
				local _, plain = pcall(host(nil).run, { "publish", "reason", "abc" }, config.repo, nil)
				test.expect(tostring(plain)):toBe("ship failed (log " .. dir .. "/logs/release.log)")
				return true
			end)
		end)
		test.it("rebases reviewed worktrees onto one tip, pushes once and restores the failing lane", function()
			Temporary.run(Temporary.root(), "batch-landing", function(home)
				local function git(cwd: string, ...: string): string
					local result = process.run({ "git", ... }, { cwd = cwd })
					assert(result.ok, result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				local origin, repo, trees = home .. "/origin.git", home .. "/repo", home .. "/trees"
				git(home, "init", "-q", "--bare", "-b", "main", origin)
				git(home, "clone", "-q", origin, repo)
				for _, cwd in { repo } do
					git(cwd, "config", "user.name", "Fixture")
					git(cwd, "config", "user.email", "fixture@example.invalid")
				end
				fs.writeStringToFile(repo .. "/base", "base\n")
				git(repo, "add", ".")
				git(repo, "commit", "-qm", "base")
				git(repo, "push", "-q", "origin", "HEAD:main")
				local originals: { [string]: string } = {}
				for _, name in { "good", "bad", "also" } do
					git(repo, "worktree", "add", "-q", "-b", "work/" .. name, trees .. "/" .. name, "main")
					fs.writeStringToFile(trees .. "/" .. name .. "/" .. name, name .. "\n")
					git(trees .. "/" .. name, "add", ".")
					git(trees .. "/" .. name, "commit", "-qm", name)
					originals[name] = git(trees .. "/" .. name, "rev-parse", "HEAD")
				end
				local releases: { string } = {}
				local checked: { string } = {}
				local policy: Landing.Policy = {
					groups = {
						rules = { { pattern = "^bad$", groups = { "shared", "reject" } } },
						named = function(_, lane)
							return { lane, "shared" }
						end,
						command = function(group)
							table.insert(checked, group)
							return { "test", group, "!=", "reject" }
						end,
					},
					config = function(_, lane, reason)
						return {
							repo = repo,
							worktree = trees .. "/" .. lane,
							branch = "work/" .. lane,
							main = "main",
							remote = "origin",
							setup = { "true" },
							check = { "true" },
							release = if reason
								then { "/bin/sh", "-c", 'test "$0" != Refused && echo "$0" >>../released', reason }
								else { "git", "merge", "--ff-only" },
						}
					end,
					lock = function()
						return home .. "/land.lock"
					end,
					queue = function()
						return home .. "/queue"
					end,
					commands = function()
						error("unexpected host")
					end,
					peers = function()
						error("unexpected peers")
					end,
				}
				local commands: Peers.Commands = {
					run = function(argv, cwd)
						if argv[1] == "/bin/sh" and argv[3]:find("released", 1, true) then
							table.insert(releases, argv[4])
						end
						local result = process.run(argv, { cwd = cwd })
						return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
					end,
					releaseRunning = function()
						return false
					end,
					waitForPoll = function() end,
				}
				local outcome = Landing.run(
					policy,
					home,
					{
						{ name = "good", reason = "Clearer errors" },
						{ name = "bad", reason = "Broken" },
						{ name = "also" },
					},
					commands,
					{
						processes = function()
							return {}
						end,
						pause = function()
							return nil
						end,
					}
				)
				test.expect(outcome.landed):toEqual({ "good", "also" })
				test.expect(outcome.failed.bad):toContain("test reject != reject")
				test.expect(table.concat(checked, " "))
					:toBe("good shared bad also reject bad shared reject good shared also")
				test.expect(releases):toEqual({ "Clearer errors" })
				test.expect(git(origin, "rev-parse", "main")):toBe(outcome.tip)
				test.expect(fs.exists(trees .. "/good")):toBeFalsy()
				test.expect(fs.exists(trees .. "/also")):toBeFalsy()
				test.expect(git(trees .. "/bad", "rev-parse", "HEAD")):toBe(originals.bad)
				test.expect(git(origin, "show", "main:also")):toBe("also")
				git(repo, "worktree", "add", "-q", "-b", "work/late", trees .. "/late", outcome.tip)
				fs.writeStringToFile(trees .. "/late/late", "late\n")
				git(trees .. "/late", "add", ".")
				git(trees .. "/late", "commit", "-qm", "late")
				local held = Landing.run(policy, home, { { name = "late", reason = "Refused" } }, commands, {
					processes = function()
						return {}
					end,
					pause = function()
						return nil
					end,
				})
				test.expect(held.landed):toEqual({ "late" })
				test.expect(held.held):toContain("release held: ")
				test.expect(git(origin, "rev-parse", "main")):toBe(held.tip)
				test.expect(fs.exists(trees .. "/late")):toBeFalsy()
				test.expect(git(repo, "branch", "--list", "work/late")):toBe("")
				test.expect(releases):toEqual({ "Clearer errors", "Refused" })
				return true
			end)
		end)
		test.it(
			"pushes nothing when setup or the check changes the lane, the check is killed or a push fails",
			function()
				Temporary.run(Temporary.root(), "landing-refusals", function(home)
					local function git(cwd: string, ...: string): string
						local result = process.run({ "git", ... }, { cwd = cwd })
						assert(result.ok, result.stderr)
						return (result.stdout:gsub("%s+$", ""))
					end
					local origin, repo, lane = home .. "/origin.git", home .. "/repo", home .. "/lane"
					git(home, "init", "-q", "--bare", "-b", "main", origin)
					git(home, "clone", "-q", origin, repo)
					git(repo, "config", "user.name", "Fixture")
					git(repo, "config", "user.email", "fixture@example.invalid")
					git(repo, "commit", "-q", "--allow-empty", "-m", "base")
					git(repo, "push", "-q", "origin", "HEAD:main")
					git(repo, "worktree", "add", "-q", "-b", "work/lane", lane, "main")
					git(lane, "commit", "-q", "--allow-empty", "-m", "change")
					local reviewed, trunk = git(lane, "rev-parse", "HEAD"), git(origin, "rev-parse", "main")
					local setup, check = "true", "true"
					local policy: Landing.Policy = {
						config = function()
							return {
								repo = repo,
								worktree = lane,
								branch = "work/lane",
								main = "main",
								remote = "origin",
								setup = { "/bin/sh", "-c", setup },
								check = { "/bin/sh", "-c", check },
								release = { "git", "merge", "--ff-only" },
							}
						end,
						lock = function()
							return home .. "/land.lock"
						end,
						queue = function()
							return home .. "/queue"
						end,
						commands = function()
							error("unexpected host")
						end,
						peers = function()
							error("unexpected peers")
						end,
					}
					local function land(): Landing.Outcome
						return Landing.run(policy, home, { { name = "lane" } }, {
							run = function(argv, cwd)
								return process.run(argv, { cwd = cwd })
							end,
							releaseRunning = function()
								return false
							end,
							waitForPoll = function() end,
						}, {
							processes = function()
								return {}
							end,
							pause = function()
								return nil
							end,
						})
					end
					local function refused(problem: string)
						local outcome = land()
						test.expect(outcome.landed):toEqual({})
						test.expect(outcome.failed.lane):toContain(problem)
						test.expect(git(origin, "rev-parse", "main")):toBe(trunk)
						test.expect(git(lane, "symbolic-ref", "--short", "HEAD")):toBe("work/lane")
					end
					setup = "echo stray >stray"
					refused("worktree has changes")
					fs.remove(lane .. "/stray")
					setup, check = "true", "git commit -q --allow-empty -m unchecked"
					refused("check changed the batch commit")
					git(lane, "reset", "-q", "--hard", reviewed)
					check = "kill -KILL $$"
					refused("ended by signal 9")
					check = "true"
					local hooks = home .. "/closed"
					fs.createDirectory(hooks)
					fs.writeStringToFile(hooks .. "/pre-receive", "#!/bin/sh\necho closed >&2\nexit 1\n")
					assert(process.run({ "chmod", "+x", hooks .. "/pre-receive" }).ok)
					git(origin, "config", "core.hooksPath", hooks)
					refused("closed")
					test.expect(git(lane, "rev-parse", "HEAD")):toBe(reviewed)
					git(origin, "config", "--unset", "core.hooksPath")
					test.expect(land().landed):toEqual({ "lane" })
					test.expect(git(origin, "rev-parse", "main")):toBe(reviewed)
					return true
				end)
			end
		)
		test.it("keeps the fetched trunk tip when another fetch rewrites FETCH_HEAD mid-batch", function()
			Temporary.run(Temporary.root(), "landing-fetch-head-race", function(home)
				local function git(cwd: string, ...: string): string
					local result = process.run({ "git", ... }, { cwd = cwd })
					assert(result.ok, result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				local origin, repo, tree = home .. "/origin.git", home .. "/repo", home .. "/tree"
				git(home, "init", "-q", "--bare", "-b", "main", origin)
				git(home, "clone", "-q", origin, repo)
				git(repo, "config", "user.name", "Fixture")
				git(repo, "config", "user.email", "fixture@example.invalid")
				fs.writeStringToFile(repo .. "/base", "base\n")
				git(repo, "add", ".")
				git(repo, "commit", "-qm", "base")
				git(repo, "push", "-q", "origin", "HEAD:main")
				git(repo, "switch", "-qc", "decoy")
				fs.writeStringToFile(repo .. "/decoy", "decoy\n")
				git(repo, "add", ".")
				git(repo, "commit", "-qm", "decoy")
				git(repo, "push", "-q", "origin", "HEAD:decoy")
				git(repo, "switch", "-q", "main")
				local trunk = git(repo, "rev-parse", "HEAD")
				git(repo, "worktree", "add", "-q", "-b", "work/lane", tree, "main")
				fs.writeStringToFile(tree .. "/lane", "lane\n")
				git(tree, "add", ".")
				git(tree, "commit", "-qm", "lane")
				local raced = false
				local commands: Peers.Commands = {
					run = function(argv, cwd)
						local result = process.run(argv, { cwd = cwd })
						if
							argv[1] == "git"
							and argv[2] == "fetch"
							and argv[#argv] == "+refs/heads/main:refs/execute/landing/trunk"
						then
							local interloper = process.run(
								{ "git", "fetch", "--no-tags", "--", "origin", "refs/heads/decoy" },
								{ cwd = repo }
							)
							assert(interloper.ok, interloper.stderr)
							raced = true
						end
						return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
					end,
					releaseRunning = function()
						return false
					end,
					waitForPoll = function() end,
				}
				local policy: Landing.Policy = {
					groups = {
						rules = {},
						named = function(_repo: string, _lane: string): { string }
							return {}
						end,
						command = function()
							return { "true" }
						end,
					},
					config = function()
						return {
							repo = repo,
							worktree = tree,
							branch = "work/lane",
							main = "main",
							remote = "origin",
							setup = { "true" },
							check = { "true" },
							release = { "git", "merge", "--ff-only" },
						}
					end,
					lock = function()
						return home .. "/land.lock"
					end,
					queue = function()
						return home .. "/queue"
					end,
					commands = function()
						return commands
					end,
					peers = function()
						return {
							processes = function(): { { pid: number, command: string } }
								return {}
							end,
							pause = function(_pid: number): (() -> ())?
								return nil
							end,
						}
					end,
				}
				local outcome = Landing.run(policy, home, { { name = "lane" } }, commands, {
					processes = function()
						return {}
					end,
					pause = function()
						return nil
					end,
				})
				test.expect(raced):toBe(true)
				test.expect(outcome.landed):toEqual({ "lane" })
				test.expect(git(origin, "rev-parse", "main~1")):toBe(trunk)
				test.expect(git(origin, "ls-tree", "-r", "--name-only", "main"):find("decoy", 1, true)):toBe(nil)
				test.expect(git(origin, "show", "main:lane")):toBe("lane")
				return true
			end)
		end)
		test.it(
			"adds groups impacted by the candidate's changed paths and runs the adopter's merged commands",
			function()
				Temporary.run(Temporary.root(), "impacted-landing", function(home)
					local function git(cwd: string, ...: string): string
						local result = process.run({ "git", ... }, { cwd = cwd })
						assert(result.ok, result.stderr)
						return (result.stdout:gsub("%s+$", ""))
					end
					local origin, repo, trees = home .. "/origin.git", home .. "/repo", home .. "/trees"
					git(home, "init", "-q", "--bare", "-b", "main", origin)
					git(home, "clone", "-q", origin, repo)
					git(repo, "config", "user.name", "Fixture")
					git(repo, "config", "user.email", "fixture@example.invalid")
					fs.writeStringToFile(repo .. "/base", "base\n")
					git(repo, "add", ".")
					git(repo, "commit", "-qm", "base")
					git(repo, "push", "-q", "origin", "HEAD:main")
					for _, name in { "ui", "core" } do
						git(repo, "worktree", "add", "-q", "-b", "work/" .. name, trees .. "/" .. name, "main")
						fs.writeStringToFile(trees .. "/" .. name .. "/" .. name, name .. "\n")
						git(trees .. "/" .. name, "add", ".")
						git(trees .. "/" .. name, "commit", "-qm", name)
					end
					local asked: { string } = {}
					local merged: { string } = {}
					local policy: Landing.Policy = {
						groups = {
							rules = {},
							named = function(_, lane)
								return { lane }
							end,
							command = function()
								error("merged commands replace per-group commands")
							end,
							impacted = function(worktree, paths, from, tip)
								test.expect(git(worktree, "diff", "--no-renames", "--name-only", from, tip))
									:toBe(table.concat(paths, "\n"))
								test.expect(fs.exists(worktree .. "/base")):toBeTruthy()
								table.insert(asked, table.concat(paths, ","))
								return if table.find(paths, "core") then { "deep", "ui" } else {}
							end,
							commands = function(groups)
								local joined = table.concat(groups, ",")
								table.insert(merged, joined)
								return { { "true" }, { "/bin/sh", "-c", 'case "$0" in *deep*) exit 1;; esac', joined } }
							end,
						},
						config = function(_, lane)
							return {
								repo = repo,
								worktree = trees .. "/" .. lane,
								branch = "work/" .. lane,
								main = "main",
								remote = "origin",
								setup = { "true" },
								check = { "true" },
								release = { "git", "merge", "--ff-only" },
							}
						end,
						lock = function()
							return home .. "/land.lock"
						end,
						queue = function()
							return home .. "/queue"
						end,
						commands = function()
							error("unexpected host")
						end,
						peers = function()
							error("unexpected peers")
						end,
					}
					local commands: Peers.Commands = {
						run = function(argv, cwd)
							local result = process.run(argv, { cwd = cwd })
							return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
						end,
						releaseRunning = function()
							return false
						end,
						waitForPoll = function() end,
					}
					local outcome = Landing.run(policy, home, { { name = "ui" }, { name = "core" } }, commands, {
						processes = function()
							return {}
						end,
						pause = function()
							return nil
						end,
					})
					test.expect(outcome.landed):toEqual({ "ui" })
					test.expect(outcome.failed.core):toContain("core,deep,ui")
					test.expect(asked[1]):toBe("core,ui")
					test.expect(merged[1]):toBe("ui,core,deep")
					test.expect(table.find(merged, "ui")):toBeTruthy()
					test.expect(git(origin, "show", "main:ui")):toBe("ui")
					return true
				end)
			end
		)
		test.it("streams each step and result line and rechecks only the groups the remaining lanes impact", function()
			Temporary.run(Temporary.root(), "streamed-landing", function(home)
				local function git(cwd: string, ...: string): string
					local result = process.run({ "git", ... }, { cwd = cwd })
					assert(result.ok, result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				local origin, repo, trees = home .. "/origin.git", home .. "/repo", home .. "/trees"
				git(home, "init", "-q", "--bare", "-b", "main", origin)
				git(home, "clone", "-q", origin, repo)
				git(repo, "config", "user.name", "Fixture")
				git(repo, "config", "user.email", "fixture@example.invalid")
				fs.writeStringToFile(repo .. "/base", "base\n")
				git(repo, "add", ".")
				git(repo, "commit", "-qm", "base")
				git(repo, "push", "-q", "origin", "HEAD:main")
				for _, name in { "a", "b" } do
					git(repo, "worktree", "add", "-q", "-b", "work/" .. name, trees .. "/" .. name, "main")
					fs.writeStringToFile(trees .. "/" .. name .. "/" .. name, name .. "\n")
					git(trees .. "/" .. name, "add", ".")
					git(trees .. "/" .. name, "commit", "-qm", name)
				end
				local written: { string } = {}
				local quiet: Peers.Source = {
					processes = function()
						return {}
					end,
					pause = function()
						return nil
					end,
				}
				local commands: Peers.Commands = {
					run = function(argv, cwd)
						if argv[1] == "/bin/sh" then
							table.insert(written, "group " .. argv[4])
						end
						local result = process.run(argv, { cwd = cwd })
						return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
					end,
					releaseRunning = function()
						return false
					end,
					waitForPoll = function() end,
				}
				local policy: Landing.Policy = {
					groups = {
						rules = {},
						named = function(_, lane)
							return if lane == "a" then { "a", "flaky" } else { lane }
						end,
						command = function(group)
							return {
								"/bin/sh",
								"-c",
								'test "$0" != flaky || test -f ../flaked || { touch ../flaked; echo "Shard flaky failed: exit 1"; exit 1; }',
								group,
							}
						end,
					},
					progress = function(line)
						table.insert(written, line)
					end,
					config = function(_, lane)
						return {
							repo = repo,
							worktree = trees .. "/" .. lane,
							branch = "work/" .. lane,
							main = "main",
							remote = "origin",
							setup = { "true" },
							check = { "true" },
							release = { "git", "merge", "--ff-only" },
						}
					end,
					lock = function()
						return home .. "/land.lock"
					end,
					queue = function()
						return home .. "/queue"
					end,
					commands = function()
						return commands
					end,
					peers = function()
						return quiet
					end,
				}
				local ok, message = Landing.command(policy, home, { "land", "--", "a", "", "b", "" })
				test.expect(ok):toBe(true)
				local groups: { string } = {}
				local landedA, ranB, landedB = 0, 0, 0
				for index, line in written do
					local group = line:match("^group (%S+)$")
					if group then
						table.insert(groups, group)
					end
					landedA = if line:find("^LANDED a ") then index else landedA
					ranB = if line == "group b" then index else ranB
					landedB = if line:find("^LANDED b ") then index else landedB
				end
				test.expect(table.concat(groups, " ")):toBe("a flaky a flaky b")
				test.expect(landedA > 0 and landedA < ranB and ranB < landedB):toBe(true)
				local text = table.concat(written, "\n")
				test.expect(text):toContain("failed groups flaky map to a")
				test.expect(text):toContain("check failed for a, b; suspects a are checked alone before b")
				test.expect(text:find("%d%d:%d%d:%d%dZ check b at %x+ since %x+")):toBeTruthy()
				test.expect(text:find("%d%d:%d%d:%d%dZ failed groups flaky: failed shards flaky")):toBeTruthy()
				local tipA = assert(message:match("LANDED a (%x+)"))
				local tipB = assert(message:match("LANDED b (%x+)"))
				test.expect(tipA ~= tipB):toBe(true)
				test.expect(git(origin, "rev-parse", "main")):toBe(tipB)
				test.expect(git(origin, "rev-parse", "main~1")):toBe(tipA)
				return true
			end)
		end)
		test.it("attributes a merged group failure to the shard its long output names, not its command text", function()
			Temporary.run(Temporary.root(), "shard-attribution", function(home)
				local function git(cwd: string, ...: string): string
					local result = process.run({ "git", ... }, { cwd = cwd })
					assert(result.ok, result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				local origin, repo, trees = home .. "/origin.git", home .. "/repo", home .. "/trees"
				git(home, "init", "-q", "--bare", "-b", "main", origin)
				git(home, "clone", "-q", origin, repo)
				git(repo, "config", "user.name", "Fixture")
				git(repo, "config", "user.email", "fixture@example.invalid")
				fs.writeStringToFile(repo .. "/base", "base\n")
				git(repo, "add", ".")
				git(repo, "commit", "-qm", "base")
				git(repo, "push", "-q", "origin", "HEAD:main")
				for _, name in { "a", "b" } do
					git(repo, "worktree", "add", "-q", "-b", "work/" .. name, trees .. "/" .. name, "main")
					fs.writeStringToFile(trees .. "/" .. name .. "/" .. name, name .. "\n")
					git(trees .. "/" .. name, "add", ".")
					git(trees .. "/" .. name, "commit", "-qm", name)
				end
				local script = ': Shard a failed: is never printed; IFS=,; for group in $0; do echo "[$group]"; i=0; '
					.. "while [ $i -lt 40 ]; do "
					.. 'echo "$group journey $i passed and unchanged"; i=$((i+1)); done; '
					.. 'if [ "$group" = b ]; then echo "✗ $group journey › keeps the long case name (1.00ms)"; '
					.. 'echo "    expected the gate"; echo "Shard $group failed: exit 1"; failed=1; fi; done; exit ${failed:-0}'
				local written: { string } = {}
				local quiet: Peers.Source = {
					processes = function()
						return {}
					end,
					pause = function()
						return nil
					end,
				}
				local commands: Peers.Commands = {
					run = function(argv, cwd)
						local result = process.run(argv, { cwd = cwd })
						return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
					end,
					releaseRunning = function()
						return false
					end,
					waitForPoll = function() end,
				}
				local policy: Landing.Policy = {
					groups = {
						rules = {},
						named = function(_, lane)
							return { lane }
						end,
						command = function()
							error("merged commands replace per-group commands")
						end,
						commands = function(groups)
							return { { "/bin/sh", "-c", script, table.concat(groups, ",") } }
						end,
					},
					progress = function(line)
						table.insert(written, line)
					end,
					config = function(_, lane)
						return {
							repo = repo,
							worktree = trees .. "/" .. lane,
							branch = "work/" .. lane,
							main = "main",
							remote = "origin",
							setup = { "true" },
							check = { "true" },
							release = { "git", "merge", "--ff-only" },
						}
					end,
					lock = function()
						return home .. "/land.lock"
					end,
					queue = function()
						return home .. "/queue"
					end,
					commands = function()
						return commands
					end,
					peers = function()
						return quiet
					end,
				}
				local ok, message = Landing.command(policy, home, { "land", "--", "a", "", "b", "" })
				test.expect(ok):toBe(false)
				local text = table.concat(written, "\n")
				test.expect(text):toContain("failed groups b map to b")
				test.expect(text):toContain("check failed for a, b; suspects b are checked alone before a")
				test.expect(text):toContain("failed shard b: exit 1; cases b journey › keeps the long case name")
				test.expect(text:find("no lane is attributed", 1, true)):toBe(nil)
				test.expect(message):toContain("failed cases b journey › keeps the long case name; full output in ")
				local log = assert(message:match("full output in (%S+)"))
				local recorded = fs.readFileToString(log)
				test.expect(recorded):toContain("[b]\nb journey 0 passed and unchanged")
				test.expect(recorded):toContain("    expected the gate\nShard b failed: exit 1")
				test.expect(git(origin, "show", "main:a")):toBe("a")
				return true
			end)
		end)
		test.it("drops only ignored evidence from the index and refuses mixed conflicts before writing", function()
			Temporary.run(Temporary.root(), "evidence", function(dir)
				local function run(argv: { string }): process.ProcessResult
					return process.run(argv, { cwd = dir })
				end
				local function git(...: string): string
					local res = run({ "git", ... })
					assert(res.ok, res.stderr)
					return res.stdout
				end
				git("init", "-qb", "main")
				git("config", "user.name", "Fixture")
				git("config", "user.email", "fixture@example.invalid")
				fs.createDirectory(dir .. "/notes")
				fs.writeStringToFile(dir .. "/.gitignore", "/notes/\n")
				local function commit(value: string)
					for _, path in { "notes/contact [phone].md", "notes-other" } do
						fs.writeStringToFile(dir .. "/" .. path, value)
					end
					git("add", "-f", "--", "notes/contact [phone].md", "notes-other", ".gitignore")
					git("commit", "-qm", value)
				end
				commit("base")
				git("switch", "-qc", "lane")
				commit("lane")
				git("switch", "-q", "main")
				commit("main")
				test.expect(run({ "git", "merge", "lane" }).ok):toBeFalsy()
				local original = git("ls-files", "-u")
				test.expect(pcall(function()
					return Conflicts.resolve({ evidenceDir = "notes" }, dir, run)
				end)):toBeFalsy()
				test.expect(git("ls-files", "-u")):toBe(original)
				git("checkout", "--ours", "--", "notes-other")
				git("add", "notes-other")
				test.expect(Conflicts.resolve({ evidenceDir = "notes" }, dir, run)):toBeTruthy()
				test.expect(git("ls-files", "--", "notes")):toBe("")
				test.expect(fs.exists(dir .. "/notes/contact [phone].md")):toBeFalsy()
				return true
			end)
		end)
		test.it("unions conflicting backlog hunks and refuses any other conflict", function()
			Temporary.run(Temporary.root(), "backlog", function(dir)
				local function run(argv: { string }): process.ProcessResult
					return process.run(argv, { cwd = dir })
				end
				local function git(...: string): string
					local result = run({ "git", ... })
					assert(result.ok, result.stderr)
					return result.stdout
				end
				local function write(path: string, bytes: string)
					fs.writeStringToFile(dir .. "/" .. path, bytes)
				end
				git("init", "-qb", "trunk")
				git("config", "user.name", "Fixture")
				git("config", "user.email", "fixture@example.invalid")
				write("queue.md", "shared\n")
				git("add", ".")
				git("commit", "-qm", "base")
				git("switch", "-qc", "work")
				write("queue.md", "lane\nshared\n")
				git("commit", "-qam", "lane change")
				git("switch", "trunk")
				write("queue.md", "trunk\nshared\n")
				git("commit", "-qam", "upstream change")
				git("switch", "work")
				test.expect(run({ "git", "rebase", "trunk" }).ok):toBeFalsy()
				local none: Conflicts.Policy = {}
				test.expect(pcall(Conflicts.resolve, none, dir, run)):toBeFalsy()
				test.expect(Conflicts.resolve({ backlog = "queue.md" }, dir, run)):toBeTruthy()
				test.expect(fs.readFileToString(dir .. "/queue.md")):toBe("trunk\nlane\nshared\n")
				return true
			end)
		end)
		test.it("recognizes the physical checkout root and excludes neighboring sessions", function()
			local source = Peers.source({ helpers = { "^worker " }, resources = {} }, "/work", 3, function()
				return "3 1 S Fri Nov 27 01:02:03 2026 coordinator\n"
					.. "4 1 S Fri Nov 27 01:02:03 2026 worker local\n"
					.. "5 1 S Fri Nov 27 01:02:03 2026 worker neighbor\n"
					.. "6 1 S Fri Nov 27 01:02:03 2026 worker physical\n"
			end, function(pid)
				return if pid == 4 then "/work/a" elseif pid == 5 then "/workers/b" else "/physical/c"
			end, function()
				return nil, nil
			end, function()
				error("unexpected signal")
			end, "/physical")
			test.expect(source.helpers()):toEqual({ a = true, c = true })
			local peers = source.processes()
			test.expect(#peers):toBe(2)
			for _, peer in peers do
				test.expect(peer.pid == 4 or peer.pid == 6):toBeTruthy()
			end
		end)
		test.it("pauses configured workers in a lane worktree whatever session started them", function()
			local policy: Peers.Policy = { helpers = { "^helper " }, resources = {}, workers = { "^lute " } }
			local source = Peers.source(policy, "/work", 3, function()
				return "3 1 S Fri Nov 27 01:02:03 2026 lute coordinator\n"
					.. "10 1 S Fri Nov 27 01:02:03 2026 session\n"
					.. "11 10 S Fri Nov 27 01:02:03 2026 lute checks\n"
					.. "12 10 S Fri Nov 27 01:02:03 2026 lute elsewhere\n"
					.. "13 11 S Fri Nov 27 01:02:03 2026 git status\n"
					.. "14 3 S Fri Nov 27 01:02:03 2026 lute own check\n"
			end, function(pid)
				return if pid == 12 then "/home" else "/work/a"
			end, function()
				return nil, nil
			end, function()
				error("unexpected signal")
			end)
			test.expect(source.helpers()):toEqual({})
			local paused: { number } = {}
			for _, peer in source.processes() do
				table.insert(paused, peer.pid)
			end
			table.sort(paused)
			test.expect(paused):toEqual({ 11, 13 })
			policy.workers = nil
			test.expect(#Peers.source(policy, "/work", 3, function()
				return "3 1 S Fri Nov 27 01:02:03 2026 lute coordinator\n"
					.. "11 1 S Fri Nov 27 01:02:03 2026 lute checks\n"
			end, function()
				return "/work/a"
			end, function()
				return nil, nil
			end, function()
				error("unexpected signal")
			end).processes()):toBe(0)
		end)
		test.it("resumes acquired peers in reverse order after a failed check", function()
			local order: { number } = {}
			local ok = pcall(function()
				return Peers.withPaused({
					processes = function()
						return { { pid = 7, command = "worker" }, { pid = 8, command = "worker" } }
					end,
					pause = function(pid: number)
						table.insert(order, pid)
						return function()
							table.insert(order, -pid)
						end
					end,
				}, function(): boolean
					error("check failed")
				end)
			end)
			test.expect(ok):toBeFalsy()
			test.expect(order):toEqual({ 7, 8, -8, -7 })
		end)

		test.it("queues only a summarized lane and parks its claim marker until landing fails", function()
			Temporary.run(Temporary.root(), "landing-report", function(dir)
				local reports: { [string]: string } = {}
				local policy: Landing.Policy = {
					config = function()
						return {
							repo = dir,
							worktree = dir,
							branch = "work/x",
							main = "main",
							remote = "origin",
							setup = {},
							check = {},
						}
					end,
					lock = function()
						return dir .. "/lock"
					end,
					queue = function()
						return dir .. "/queue"
					end,
					commands = function()
						error("unexpected host")
					end,
					peers = function()
						error("unexpected peers")
					end,
					report = function(_, lane)
						return reports[lane]
					end,
					markers = function(repo)
						return { claimed = repo .. "/doing", landing = repo .. "/landing" }
					end,
					progress = function() end,
				}
				local function enqueue(lane: string): (boolean, string)
					return Landing.command(policy, dir, { "land", "enqueue", lane })
				end
				fs.createDirectory(dir .. "/doing")
				for _, lane in { "missing", "good" } do
					fs.writeStringToFile(dir .. "/doing/" .. lane .. ".txt", "brief\n")
				end
				local ok, message = enqueue("missing")
				test.expect(ok):toBe(false)
				test.expect(message):toContain("FAIL missing: full output in")
				test.expect(message):toContain("no report")
				test.expect(fs.exists(dir .. "/doing/missing.txt")):toBe(true)
				reports.short = "Verdict: ready\nCommits: a1\nWork was done.\n"
				ok, message = enqueue("short")
				test.expect(ok):toBe(false)
				test.expect(message):toContain("one Checks: line")
				reports.good =
					"Verdict: ready\nCommits: a1\nChecks: spec 0\nFrames: none\nUnproven: none\nNext: land\n\nDetail.\n"
				ok, message = enqueue("good")
				test.expect(ok):toBe(true)
				test.expect(message):toContain("QUEUED")
				test.expect(fs.exists(dir .. "/doing/good.txt")):toBe(false)
				test.expect(fs.readFileToString(dir .. "/landing/good.txt")):toBe("brief\n")
				ok, message = Landing.command(policy, dir, { "land", "hold", "good" })
				test.expect(ok):toBe(true)
				test.expect(message:match("^HOLD %d+%-good: it lands alone in the next batch")):toBeTruthy()
				ok, message = Landing.command(policy, dir, { "land", "front", "good" })
				test.expect(ok):toBe(true)
				test.expect(message:match("^FRONT %d+%-good: ")):toBeTruthy()
				ok, message = Landing.command(policy, dir, { "land", "front", "missing" })
				test.expect(ok):toBe(false)
				test.expect(message):toBe("FAIL missing: missing is not in the landing queue")
				ok, message = Landing.command(policy, dir, { "land", "hold" })
				test.expect(ok):toBe(false)
				test.expect(message):toBe(Landing.USAGE)
				ok, message = Landing.command(policy, dir, { "land", "--", "good", "" })
				test.expect(ok):toBe(false)
				test.expect(message):toContain("FAIL good:")
				test.expect(fs.readFileToString(dir .. "/doing/good.txt")):toBe("brief\n")
				test.expect(fs.exists(dir .. "/landing/good.txt")):toBe(false)
				return true
			end)
		end)
	end)
	test.describe("enqueue checks", function()
		test.it("refuses a lane whose worktree holds sed backup files beside tracked files", function()
			Temporary.run(Temporary.root(), "landing-strays", function(dir)
				local tree = dir .. "/tree"
				fs.createDirectory(tree, { makeParents = true })
				local function git(argv: { string }, cwd: string): string
					local result = process.run(argv, { cwd = cwd })
					assert(result.ok, result.stderr)
					return result.stdout
				end
				git({ "git", "init", "-q", "-b", "main" }, tree)
				git({ "git", "config", "user.name", "Fixture" }, tree)
				git({ "git", "config", "user.email", "fixture@example.invalid" }, tree)
				local files: { [string]: string } = {
					["src/a.luau"] = "return 1\n",
					["docs/b.md"] = "# B\n",
					["docs/b.md-e"] = "# Old B\n",
				}
				for name, text in files do
					fs.createDirectory(tree .. "/" .. assert(name:match("^(.*)/[^/]+$")), { makeParents = true })
					fs.writeStringToFile(tree .. "/" .. name, text)
				end
				git({ "git", "add", "-A" }, tree)
				git({ "git", "commit", "-q", "-m", "base" }, tree)
				fs.writeStringToFile(tree .. "/src/a.luau-e", "return 0\n")
				fs.writeStringToFile(tree .. "/src/new-e", "unrelated\n")
				test.expect(Landing.strays(git, tree)):toEqual({ "docs/b.md-e", "src/a.luau-e" })
				local policy: Landing.Policy = {
					config = function()
						return {
							repo = dir,
							worktree = tree,
							branch = "main",
							main = "main",
							remote = "origin",
							setup = {},
							check = {},
						}
					end,
					lock = function()
						return dir .. "/lock"
					end,
					queue = function()
						return dir .. "/queue"
					end,
					commands = function()
						error("unexpected host")
					end,
					peers = function()
						error("unexpected peers")
					end,
					git = git,
				}
				local ok, message = Landing.command(policy, dir, { "land", "enqueue", "lane" })
				test.expect(ok):toBe(false)
				test.expect(message):toBe(
					"FAIL lane: stray sed backup files beside tracked files in "
						.. tree
						.. ": docs/b.md-e, src/a.luau-e; remove them from the worktree and the lane's commits, then enqueue again"
				)
				test.expect(fs.exists(dir .. "/queue")):toBe(false)
				fs.remove(tree .. "/src/a.luau-e")
				git({ "git", "rm", "-q", "docs/b.md-e" }, tree)
				git({ "git", "commit", "-q", "-m", "drop backup" }, tree)
				ok, message = Landing.command(policy, dir, { "land", "enqueue", "lane" })
				test.expect(ok):toBe(true)
				test.expect(message):toContain("QUEUED")
				return true
			end)
		end)
	end)
	test.describe("failure names", function()
		test.it("names the failing shards and cases first and points at the full output", function()
			local detail = "lute guardrails --shards a,b: [a]\nnoise\n✗ first case (1.25ms)\n  expected 1\n"
				.. "✗ second case (0.50ms)\n✗ first case (1.00ms)\nShard a failed: exit 1\nShard b failed: exit 1\n"
			local names = Failure.names(detail)
			test.expect(names.shards):toEqual({ "a", "b" })
			test.expect(names.cases):toEqual({ "first case", "second case" })
			test.expect(Failure.summary(detail, "/logs/x.log"))
				:toBe("failed shards a, b; failed cases first case | second case; full output in /logs/x.log")
			test.expect(Failure.summary("rebase conflict\nin x", "/logs/x.log"))
				:toBe("full output in /logs/x.log; rebase conflict in x")
			local many = ""
			for index = 1, 6 do
				many ..= ("✗ case %d (1.00ms)\n"):format(index)
			end
			test.expect(Failure.summary(many, nil)):toBe("failed cases case 1 | case 2 | case 3 | case 4 and 2 more")
			test.expect(
				Failure.names(
					"case opens: failed expected a panel\n"
						.. "case src/panel.verify.luau::opens: failed expected a panel\n"
						.. "case src/input.verify.luau::handles keys: timed_out after 1s\n"
						.. "case src/menu.verify.luau::closes: passed \n"
				).cases
			):toEqual({ "src/panel.verify.luau::opens", "src/input.verify.luau::handles keys" })
		end)
		test.it("names each failing shard with the cases printed before its failure line", function()
			local many = "[c]\n"
			for index = 1, 6 do
				many ..= ("✗ case %d (1.00ms)\n"):format(index)
			end
			local detail = "lute guardrails --shards a,b,c,d: [a]\n✗ first case (1.25ms)\n  expected 1\n"
				.. "✗ first case (1.00ms)\nShard a failed: exit 1\n[d]\npassed shard d (3/3)\nShard b failed: timed out\n"
				.. many
				.. "Shard c failed: exit 1\n"
			test.expect(Failure.shardLines(detail)):toEqual({
				"failed shard a: exit 1; cases first case",
				"failed shard b: timed out",
				"failed shard c: exit 1; cases case 1 | case 2 | case 3 | case 4 and 2 more",
			})
			test.expect(Failure.shardLines("rebase conflict in x")):toEqual({})
		end)
		test.it("keeps the full failed output in a log the result line names", function()
			Temporary.run(Temporary.root(), "failure-log", function(dir)
				local output = "guardrail noise\n✗ the failing case (2.00ms)\nShard home-tools failed: exit 1\n"
				local quiet: Peers.Source = {
					processes = function()
						return {}
					end,
					pause = function()
						return nil
					end,
				}
				local policy: Landing.Policy = {
					config = function()
						return {
							repo = dir,
							worktree = dir,
							branch = "work/x",
							main = "main",
							remote = "origin",
							setup = {},
							check = {},
						}
					end,
					lock = function()
						return dir .. "/lock"
					end,
					queue = function()
						return dir .. "/queue"
					end,
					commands = function()
						return {
							run = function(): Peers.Result
								return { exitcode = 1, stdout = output, stderr = "waiting for slots" }
							end,
							releaseRunning = function()
								return false
							end,
							waitForPoll = function() end,
						}
					end,
					peers = function()
						return quiet
					end,
				}
				local written: { string } = {}
				policy.progress = function(line)
					table.insert(written, line)
				end
				local ok, message = Landing.command(policy, dir, { "land", "broken" })
				test.expect(ok):toBe(false)
				test.expect(message):toContain("FAIL broken: failed shards home-tools; failed cases the failing case; ")
				test.expect(written):toEqual({ message })
				local log = assert(message:match("full output in (%S+)"))
				test.expect(fs.readFileToString(log)):toContain(output)
				test.expect(fs.readFileToString(log)):toContain("waiting for slots")
				test.expect(select(2, message:gsub("\n", ""))):toBe(0)
				return true
			end)
		end)
	end)
	test.describe("detached releases", function()
		test.it(
			"lands without waiting, coalesces a running release into one pending tip and records a held release",
			function()
				Temporary.run(Temporary.root(), "detached-release", function(home)
					local function git(cwd: string, ...: string): string
						local result = process.run({ "git", ... }, { cwd = cwd })
						assert(result.ok, result.stderr)
						return (result.stdout:gsub("%s+$", ""))
					end
					local origin, repo, trees = home .. "/origin.git", home .. "/repo", home .. "/trees"
					git(home, "init", "-q", "--bare", "-b", "main", origin)
					git(home, "clone", "-q", origin, repo)
					git(repo, "config", "user.name", "Fixture")
					git(repo, "config", "user.email", "fixture@example.invalid")
					fs.writeStringToFile(repo .. "/base", "base\n")
					git(repo, "add", ".")
					git(repo, "commit", "-qm", "base")
					git(repo, "push", "-q", "origin", "HEAD:main")
					local function lane(name: string)
						git(repo, "worktree", "add", "-q", "-b", "work/" .. name, trees .. "/" .. name, "main")
						fs.writeStringToFile(trees .. "/" .. name .. "/" .. name, name .. "\n")
						git(trees .. "/" .. name, "add", ".")
						git(trees .. "/" .. name, "commit", "-qm", name)
					end
					local spawned: { string } = {}
					local alive: { [number]: boolean } = {}
					local hold: string? = nil
					local function host(): LandHost.Policy
						return {
							conflicts = {},
							timeout = function()
								return 120
							end,
							summary = function(text)
								return text
							end,
							releaseRunning = function()
								error("a detached landing never waits for a release")
							end,
							releaseLog = function(config)
								return home .. "/logs/" .. (config.branch:match("[^/]+$") or "") .. ".log"
							end,
							releaseHold = function()
								return hold
							end,
							detach = {
								state = function()
									return home .. "/state"
								end,
								resume = function()
									return { "land" }
								end,
							},
						}
					end
					local deps: LandHost.Deps = {
						run = function(argv, options)
							if argv[1] == "/bin/sh" and argv[3] and argv[3]:find("echo $!", 1, true) then
								table.insert(spawned, argv[3])
								alive[4240 + #spawned] = true
								return {
									ok = true,
									exitcode = 0,
									stdout = tostring(4240 + #spawned) .. "\n",
									stderr = "",
								}
							end
							return process.run(argv, options)
						end,
						releaseRunning = function()
							error("a detached landing never waits for a release")
						end,
						interrupted = function()
							return false
						end,
						owner = function(pid)
							return if alive[pid] then "owner" .. pid else nil
						end,
					}
					local noPeers: Peers.Source = {
						processes = function()
							return {}
						end,
						pause = function()
							return nil
						end,
					}
					local policy: Landing.Policy = {
						config = function(_, name, reason)
							return {
								repo = repo,
								worktree = trees .. "/" .. name,
								branch = "work/" .. name,
								main = "main",
								remote = "origin",
								setup = { "true" },
								check = { "true" },
								release = if reason
									then { "ship", "sequence", reason }
									else { "git", "merge", "--ff-only" },
							}
						end,
						lock = function()
							return home .. "/land.lock"
						end,
						queue = function()
							return home .. "/queue"
						end,
						commands = function(config)
							return LandHost.new(host(), config, deps)
						end,
						peers = function()
							return noPeers
						end,
					}
					local function land(name: string, reason: string?): Batch.Outcome
						lane(name)
						return Landing.run(policy, home, { { name = name, reason = reason } })
					end
					local function token(): string
						local record = fs.readFileToString(home .. "/state/running")
						return assert(record:match('"token":"([^"]+)"'))
					end
					local function finish(code: string)
						fs.writeStringToFile(home .. "/state/" .. token() .. ".status", code .. "\n")
					end

					local first = land("first", "Clearer errors")
					test.expect(first.landed):toEqual({ "first" })
					test.expect(first.held):toBe("release started: " .. home .. "/logs/first.log")
					test.expect(#spawned):toBe(1)
					test.expect(spawned[1]):toContain("'ship' 'sequence' 'Clearer errors' '" .. first.tip .. "'")
					test.expect(spawned[1]):toContain("exec 'land' 'release-done' '")
					test.expect(git(origin, "rev-parse", "main")):toBe(first.tip)
					test.expect(git(repo, "rev-parse", "HEAD")):toBe(first.tip)
					test.expect(fs.exists(trees .. "/first")):toBeFalsy()

					local second = land("second", "Faster search")
					test.expect(second.landed):toEqual({ "second" })
					test.expect(second.held):toContain("release pending: " .. second.tip)
					local third = land("third", "Clearer errors")
					local fourth = land("fourth")
					test.expect(fourth.held):toContain("release pending: " .. fourth.tip)
					test.expect(third.landed):toEqual({ "third" })
					test.expect(#spawned):toBe(1)
					test.expect(git(origin, "rev-parse", "main")):toBe(fourth.tip)
					test.expect(git(repo, "rev-parse", "HEAD")):toBe(first.tip)
					test.expect(fs.readFileToString(home .. "/state/pending")):toContain(fourth.tip)

					finish("0")
					local settled = Landing.settle(policy, home, token(), nil)
					test.expect(settled):toBe("release started: " .. home .. "/logs/fourth.log")
					test.expect(#spawned):toBe(2)
					test.expect(spawned[2])
						:toContain("'ship' 'sequence' 'Faster search; Clearer errors' '" .. fourth.tip .. "'")
					test.expect(git(repo, "rev-parse", "HEAD")):toBe(fourth.tip)
					test.expect(fs.exists(home .. "/state/pending")):toBeFalsy()

					hold = "stage refused"
					finish("1")
					local held = Landing.settle(policy, home, token(), nil)
					test.expect(held)
						:toBe("release held: ship failed: stage refused (log " .. home .. "/logs/fourth.log)")
					test.expect(fs.exists(home .. "/state/running")):toBeFalsy()
					test.expect(git(origin, "rev-parse", "main")):toBe(fourth.tip)
					local ledger = fs.readFileToString(home .. "/state/releases")
					test.expect(ledger):toContain("PENDING " .. fourth.tip)
					test.expect(ledger):toContain("HELD " .. fourth.tip .. " release held: ship failed: stage refused")
					test.expect(Landing.settle(policy, home, "stale", nil)):toBe("STALE stale")

					local fifth = land("fifth", "Calmer queues")
					test.expect(fifth.held):toBe("release started: " .. home .. "/logs/fifth.log")
					alive[4243] = nil
					hold = nil
					local sixth = land("sixth")
					test.expect(sixth.held):toBe(nil)
					test.expect(#spawned):toBe(3)
					test.expect(git(repo, "rev-parse", "HEAD")):toBe(sixth.tip)
					test.expect(fs.readFileToString(home .. "/state/releases"))
						:toContain("HELD " .. fifth.tip .. " release held: ship failed (log")
					return true
				end)
			end
		)
		test.it("passes the batch size to precheck commands and still accepts four parameters", function()
			Temporary.run(Temporary.root(), "precheck-batch-size", function(home)
				local origin, repo = home .. "/origin.git", home .. "/repo"
				local function git(cwd: string, ...: string): string
					local result = process.run({ "git", ... }, { cwd = cwd })
					assert(result.ok, result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				git(home, "init", "-q", "--bare", "-b", "main", origin)
				git(home, "clone", "-q", origin, repo)
				git(repo, "config", "user.name", "Fixture")
				git(repo, "config", "user.email", "fixture@example.invalid")
				git(repo, "commit", "--allow-empty", "-qm", "base")
				git(repo, "push", "-q", "origin", "HEAD:main")
				for _, name in { "a", "b", "c", "d" } do
					local tree = home .. "/" .. name
					git(repo, "worktree", "add", "-qb", "work/" .. name, tree)
					fs.writeStringToFile(tree .. "/" .. name, name)
					git(tree, "add", ".")
					git(tree, "commit", "-qm", name)
				end
				local sizes: { [string]: number } = {}
				local ran: { string } = {}
				local function policy(
					commands: (Landing.Config, string, { string }, string, number?) -> { { string } }
				): Landing.Policy
					return {
						precheck = { pool = { directory = home .. "/slots", limit = 1 }, commands = commands },
						config = function(_, name)
							return {
								repo = repo,
								worktree = home .. "/" .. name,
								branch = "work/" .. name,
								main = "main",
								remote = "origin",
								setup = { "true" },
								check = { "true" },
								release = { "true" },
							}
						end,
						commands = function(): Peers.Commands
							return {
								run = function(argv, cwd): Peers.Result
									if argv[1] == "static" or argv[1] == "isolated" then
										table.insert(ran, table.concat(argv, " "))
										return { exitcode = 0, stdout = "", stderr = "" }
									end
									return process.run(argv, { cwd = cwd })
								end,
								releaseRunning = function()
									return false
								end,
								waitForPoll = function() end,
							}
						end,
						peers = function(): Peers.Source
							return {
								processes = function()
									return {}
								end,
								pause = function()
									return nil
								end,
							}
						end,
						lock = function()
							return home .. "/lock"
						end,
						queue = function()
							return home .. "/queue"
						end,
						progress = function() end,
					}
				end
				local sized = policy(function(_, name, _, _, batchSize)
					sizes[name] = assert(batchSize)
					local commands = { { "static", name } }
					if batchSize > 1 then
						table.insert(commands, { "isolated", name })
					end
					return commands
				end)
				local function land(source: Landing.Policy, ...: string)
					local ok, message = Landing.command(source, home, { "land", ... })
					assert(ok, message)
				end
				land(sized, "enqueue", "a")
				test.expect(sizes):toEqual({ a = 1 })
				land(sized, "a")
				test.expect(sizes):toEqual({ a = 1 })
				test.expect(ran):toEqual({ "static a", "static a" })
				table.clear(sizes)
				table.clear(ran)
				land(sized, "--", "b", "", "c", "", "b", "")
				test.expect(sizes):toEqual({ b = 2, c = 2 })
				table.sort(ran)
				test.expect(ran):toEqual({ "isolated b", "isolated c", "static b", "static c" })
				table.clear(ran)
				local function fourParameters(
					_: Landing.Config,
					name: string,
					paths: { string },
					base: string
				): { { string } }
					test.expect(paths):toEqual({ name })
					test.expect(#base):toBe(40)
					return { { "static", name } }
				end
				land(policy(fourParameters), "d")
				test.expect(ran):toEqual({ "static d" })
				return true
			end)
		end)
	end)
end
