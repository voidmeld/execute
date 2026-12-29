--!strict
local Double = require("./test-double")
local fs = require("@std/fs")
local spec = require("./spec")
local Batch = require("./lib/land-batch")
local Landing = require("./lib/landing")
local Queue = require("./lib/land-queue")
local Peers = require("./lib/lane-peers")
local LandHost = require("./lib/land-host")
return spec(function(it, expect, describe, inDirectory)
	describe("reviewed landings", function()
		it("bisects failures and releases each verified prefix with its own reasons", function()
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
			expect(outcome.landed):toEqual({ "a", "b", "d" })
			expect(outcome.failed.c):toContain("check failed")
			expect(outcome.tip):toBe("main+a+b+d")
			expect(released):toEqual({ "Fix sign-in", "Faster search" })
			expect(events[5]):toBe("check main+a+b+c+d")
			expect(outcome.failed.a):toBe(nil)
			events = {}
			local conflicted = Batch("main", { { name = "a" }, { name = "b" } }, steps({ a = true }, {}))
			expect(conflicted.landed):toEqual({ "b" })
			expect(events):toEqual({ "apply a", "apply b", "check main+b", "publish main+b" })
			local broken = steps({}, {})
			broken.publish = function(_tip: string, _reason: string?): string?
				error("Pushed main+a. release failed", 0)
				return nil
			end
			local failed = Batch("main", { { name = "a", reason = "Release" } }, broken)
			expect(failed.landed):toEqual({})
			expect(failed.failed.a):toContain("release failed")
			local held = steps({}, {})
			held.publish = function(_tip: string, _reason: string?): string?
				return "release held: stage refused"
			end
			local pushed = Batch("main", { { name = "a", reason = "Release" }, { name = "b" } }, held)
			expect(pushed.landed):toEqual({ "a", "b" })
			expect(pushed.tip):toBe("main+a+b")
			expect(pushed.held):toBe("release held: stage refused")
			expect(next(pushed.failed)):toBe(nil)
		end)
		it("publishes each verified prefix before the rest of the search ends", function()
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
			expect(outcome.landed):toEqual({ "a", "b", "c" })
			expect(outcome.tip):toBe("main+a+b+c")
			expect(released):toEqual({ "One; Two", "" })
			expect(events):toEqual({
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
			expect(later.failed.a):toContain("push refused")
			expect(later.landed):toEqual({ "b" })
		end)
		it("checks the lanes a failure is attributed to alone and lands the rest as one group", function()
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
						expect(detail):toBe(problem)
						expect(lines[#lines]):toBe(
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
			expect(outcome.landed):toEqual({ "a", "b", "d" })
			expect(outcome.failed.c):toContain("Shard ui failed")
			expect(outcome.tips):toEqual({ a = "main+a+b+d", b = "main+a+b+d", d = "main+a+b+d" })
			expect(events):toEqual({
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
			expect(lines[2]):toBe("check failed for a, b, c, d; suspects c are checked alone before a, b, d")
			events = {}
			lines = {}
			local everyone = Batch("main", entries, steps("c", { "a", "b", "c", "d" }))
			expect(everyone.landed):toEqual({ "a", "b", "d" })
			expect(events[3]):toBe("check a,b since main")
			expect(lines[2]):toContain("no lane is attributed, so bisecting a, b then c, d")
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
			expect(passed.landed):toEqual({ "a", "b" })
			expect(passed.tips):toEqual({ a = "main+a", b = "main+a+b" })
			expect(events):toEqual({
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
		inDirectory(
			"takes at most maxBatch queued entries and leaves the rest for the next batch",
			"max-batch",
			function(dir)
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
				expect(batches):toEqual({ "one two" })
				expect(Queue.held(dir).three):toBeTruthy()
				Queue.drain(dir, dir, land, function() end, nil, nil, nil, 2)
				Queue.drain(dir, dir, land, function() end, nil, nil, nil, 2)
				expect(batches):toEqual({ "one two", "three four", "five" })
			end
		)
		inDirectory(
			"takes the oldest lane branches first, then a front entry, and lands a held entry alone",
			"queue-order",
			function(dir)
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
				expect(Queue.waiting(dir)):toBe(4)
				drain(age)
				for _, lane in { "c", "a", "b" } do
					Queue.enqueue(dir, lane)
				end
				drain(nil)
				for _, lane in { "first", "second", "third", "fourth" } do
					Queue.enqueue(dir, lane)
				end
				expect(Queue.front(dir, "third"):match("^%d+%-third$")):toBeTruthy()
				drain(age)
				for _, lane in { "p", "q", "r" } do
					Queue.enqueue(dir, lane)
				end
				Queue.hold(dir, "q")
				drain(age)
				expect(Queue.held(dir).p):toBeTruthy()
				expect(Queue.waiting(dir)):toBe(2)
				drain(age)
				expect(batches):toEqual({
					"old middle young unknown",
					"c a b",
					"third first second fourth",
					"q",
					"p r",
				})
				local held, problem = pcall(Queue.hold, dir, "absent")
				expect(held):toBe(false)
				expect(tostring(problem)):toContain("absent is not in the landing queue")
				expect(Queue.waiting(dir)):toBe(0)
				for _, file in fs.listDirectory(dir) do
					expect(file.name:match("%.hold$") or file.name:match("%.front$")):toBeNil()
				end
			end
		)
		inDirectory(
			"follows a detached batch through the entry it started first, not the lowest sequence",
			"queue-order-detached",
			function(dir)
				Queue.enqueue(dir, "newer")
				local older = assert(Queue.enqueue(dir, "older"):match("^(.+)%.txt$"))
				local owner: string? = "running"
				local lines: { string } = {}
				local function tick()
					Queue.drain(
						dir,
						dir,
						function(_, entries)
							expect(entries[1].name):toBe("older")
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
				expect(fs.readFileToString(dir .. "/" .. older .. ".pid")):toBe("77\nrunning")
				fs.writeStringToFile(dir .. "/" .. older .. ".log", "LANDED older abc\nLANDED newer def\n")
				tick()
				expect(table.concat(lines, "\n")):toContain("LANDED older abc")
				expect(table.concat(lines, "\n")):toContain("LANDED newer def")
				owner = nil
				tick()
				expect(Queue.held(dir).older):toBeFalsy()
				expect(Queue.held(dir).newer):toBeFalsy()
				expect(Queue.failed(dir).newer):toBeFalsy()
			end
		)
		inDirectory(
			"records a pushed landing whose release held as landed with its one-line note",
			"held-release",
			function(dir)
				Queue.enqueue(dir, "pushed", "publish")
				Queue.drain(dir, dir, function()
					return "LANDED pushed abc123 release held: ship failed: stage refused (log /logs/ship.log)  \nnoise"
				end, function() end)
				expect(Queue.failed(dir).pushed):toBeFalsy()
				expect(Queue.held(dir).pushed):toBeFalsy()
				expect(fs.readFileToString(dir .. "/results")):toContain(
					"\tLANDED pushed abc123 release held: ship failed: stage refused (log /logs/ship.log)\n"
				)
			end
		)
		inDirectory("summarizes a failed release log through the host policy", "release-summary", function(dir)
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
						timeout = Double.returns(60),
						summary = function(text)
							return text
						end,
						releaseRunning = Double.returns(false),
						releaseLog = function()
							return dir .. "/logs/release.log"
						end,
						releaseHold = function(log)
							expect(log):toBe(dir .. "/logs/release.log")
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
						releaseRunning = Double.returns(false),
						interrupted = Double.returns(false),
					}
				)
			end
			local ok, problem =
				pcall(host("production check refused").run, { "publish", "reason", "abc" }, config.repo, nil)
			expect(ok):toBeFalsy()
			expect(tostring(problem)):toBe("ship failed: production check refused (log " .. dir .. "/logs/release.log)")
			local _, plain = pcall(host(nil).run, { "publish", "reason", "abc" }, config.repo, nil)
			expect(tostring(plain)):toBe("ship failed (log " .. dir .. "/logs/release.log)")
		end)
	end)
end)
