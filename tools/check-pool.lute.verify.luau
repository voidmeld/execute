--!strict
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local CheckPool = require("./lib/check-pool")
local Runner = require("./lib/check-runner")
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")

local function fixture(work: (CheckPool.Pool) -> ())
	Temporary.run(Temporary.root(), "check-pool", function(root)
		local deadline = os.clock() + 10
		work({
			directory = root .. "/nested/pool",
			limits = { total = 2, heavy = 1, jobs = 2 },
			identity = function(pid)
				return if pid == process.pid() then "live" else nil
			end,
			waitForSlot = function()
				assert(os.clock() < deadline, "slot wait timed out")
				task.wait(0.005)
			end,
		})
		return true
	end)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	test.it("defaults, validates and clamps pool limits", function()
		expect(CheckPool.limits()):toEqual({ total = 4, heavy = 2, jobs = 4 })
		expect(CheckPool.limits({ total = "3", heavy = "5", jobs = "9" })):toEqual({ total = 3, heavy = 3, jobs = 3 })
		expect(CheckPool.limits({ defaultTotal = 6, defaultHeavy = 3, jobs = "2" })):toEqual({
			total = 6,
			heavy = 3,
			jobs = 2,
		})
		expect((pcall(function()
			CheckPool.limits({ jobs = "0" })
		end))):toBe(false)
	end)

	test.it("shares both limits across independent callers without holding total while waiting for heavy", function()
		fixture(function(pool)
			local total, heavy, peak, peakHeavy, done = 0, 0, 0, 0, 0
			local errors: { string } = {}
			for _, large in { true, true, false, false } do
				task.spawn(function()
					local ok, err = pcall(function()
						CheckPool.withSlot(pool, large, function()
							total += 1
							if large then
								heavy += 1
							end
							peak = math.max(peak, total)
							peakHeavy = math.max(peakHeavy, heavy)
							task.wait(0.05)
							if large then
								heavy -= 1
							end
							total -= 1
							return true
						end)
					end)
					if not ok then
						table.insert(errors, tostring(err))
					end
					done += 1
				end)
			end
			while done < 4 do
				task.wait(0.005)
			end
			expect(errors):toEqual({})
			expect(peak):toBe(2)
			expect(peakHeavy):toBe(1)
		end)
	end)

	test.it("skips a blocked heavy job and drains each phase before the next", function()
		fixture(function(pool)
			local light, finished = false, 0
			local jobs: { CheckPool.Job } = {
				{
					id = "first",
					heavy = true,
					run = function()
						local deadline = os.clock() + 2
						while not light do
							assert(os.clock() < deadline, "light job blocked")
							task.wait(0.005)
						end
					end,
				},
				{
					id = "second",
					heavy = true,
					run = function()
						assert(light)
					end,
				},
				{
					id = "light",
					run = function()
						light = true
					end,
				},
			}
			local result = CheckPool.run(
				pool,
				{ jobs, { {
					id = "later",
					run = function()
						assert(finished == 3)
					end,
				} } },
				{
					onFinish = function(event)
						assert(event.passed and event.seconds >= 0)
						finished += 1
					end,
				}
			)
			expect(result.failed):toEqual({})
			expect(result.passed[4]):toBe("later")
			expect(finished):toBe(4)
		end)
	end)

	test.it("stops queued work by default, supports collecting failures and drains on reporter error", function()
		fixture(function(pool)
			local ran = false
			local bad: CheckPool.Job = {
				id = "bad",
				run = function()
					error("broken", 0)
				end,
			}
			local nextJob: CheckPool.Job = {
				id = "next",
				run = function()
					ran = true
				end,
			}
			local result = CheckPool.run(pool, { { bad }, { nextJob } })
			expect(ran):toBe(false)
			expect(result.failed[1].detail):toBe("broken")
			expect(result.durations.bad):toBe(result.failed[1].seconds)
			expect(CheckPool.run(pool, { { bad }, { nextJob } }, { failFast = false }).passed):toEqual({ "next" })
			local started, drained = false, false
			nextJob.run = function()
				local deadline = os.clock() + 2
				while not started do
					assert(os.clock() < deadline, "second job did not start")
					task.wait(0.005)
				end
			end
			local ok, err = pcall(function()
				CheckPool.run(pool, {
					{
						nextJob,
						{
							id = "slow",
							run = function()
								started = true
								task.wait(0.05)
								drained = true
							end,
						},
					},
				}, {
					onFinish = function()
						error("report", 0)
					end,
				})
			end)
			expect(ok):toBe(false)
			expect(err):toBe("report")
			expect(drained):toBe(true)
		end)
	end)

	test.it("reaps stale owners in both tiers", function()
		fixture(function(pool)
			pool.limits = { total = 1, heavy = 1, jobs = 1 }
			for _, tier in { "total", "heavy" } do
				local path = pool.directory .. "/" .. tier .. "/slot-1"
				fs.createDirectory(path, { makeParents = true })
				fs.writeStringToFile(path .. "/999999.dead.worker", "")
			end
			expect(CheckPool.withSlot(pool, true, function()
				return 42
			end)):toBe(42)
		end)
	end)

	test.it("releases both slots and priority markers on failure", function()
		fixture(function(pool)
			pool.priority = true
			pool.shard = "worker"
			local ok, err = pcall(function()
				CheckPool.withSlot(pool, true, function(): boolean
					error("failed", 0)
				end)
			end)
			expect(ok):toBe(false)
			expect(err):toBe("failed")
			for _, tier in { "total", "heavy" } do
				for _, dir in { "slot-1", "priority" } do
					expect(fs.listDirectory(pool.directory .. "/" .. tier .. "/" .. dir)):toEqual({})
				end
			end
		end)
	end)

	test.it("filters hits and recorded passes and only reuses a clean Git tree", function()
		local recorded: { string } = {}
		local function lookup(names: { string }): CheckPool.PassPlan
			expect(names):toEqual({ "a", "b", "c" })
			return {
				hits = { "c", "skip", "a", "other" },
				pending = { "b", "skip", "other" },
				passed = function(done)
					assert(#done > 0)
					recorded = done
				end,
			}
		end
		local plan = CheckPool.reuse({ "a", "skip", "b", "c" }, lookup, function(name)
			return name ~= "skip"
		end)
		expect(plan.run):toEqual({ "skip", "b" })
		expect(plan.reused):toEqual({ "a", "c" })
		plan.record({ "skip", "other", "a" })
		plan.record({ "b", "other", "skip" })
		expect(recorded):toEqual({ "b" })
		CheckPool.reuse({ "skip" }, function()
			error("unexpected lookup")
		end, function()
			return false
		end).record({ "skip" })
		Temporary.run(Temporary.root(), "pool-cache", function(root)
			local cache = Runner.host(root .. "/.git/passes", "runtime", process.run)
			local git = cache.git(root)
			assert(git({ "init", "--quiet" }))
			assert(git({
				"-c",
				"user.name=Test",
				"-c",
				"user.email=test@example.com",
				"commit",
				"--quiet",
				"--allow-empty",
				"-m",
				"initial",
			}))
			local function reuse()
				return CheckPool.reuse({ "test", "lint" }, function(names)
					return Runner.plan(cache, root, names)
				end)
			end
			reuse().record({ "test" })
			local clean = reuse()
			expect(clean.reused):toEqual({ "test" })
			fs.writeStringToFile(root .. "/dirty", "change")
			clean.record({ "lint" })
			expect(reuse().run):toEqual({ "test", "lint" })
			fs.remove(root .. "/dirty")
			expect(reuse().run):toEqual({ "lint" })
			return true
		end)
	end)

	test.it(
		"waits on admission pressure for heavy work, lets light work proceed and fails after maxWaitSeconds",
		function()
			fixture(function(pool)
				local checks = 0
				local clockNow = 100
				pool.clock = function()
					return clockNow
				end
				pool.waitForSlot = function(seconds: number)
					clockNow += seconds
				end
				pool.admission = CheckPool.pressureGuard(function()
					checks += 1
					if checks < 3 then
						return {
							sample = { average = 36, cores = 12 },
							swap = { totalMiB = 30720, usedMiB = 29696, freeMiB = 1024, ratio = 29696 / 30720 },
						}
					end
					return {
						sample = { average = 8, cores = 12 },
						swap = { totalMiB = 30720, usedMiB = 10240, freeMiB = 20480, ratio = 1 / 3 },
					}
				end, nil, false, { sampleSeconds = 0 })
				expect(CheckPool.withSlot(pool, false, function()
					return "light-ok"
				end)):toBe("light-ok")
				expect(checks):toBe(0)
				expect(CheckPool.withSlot(pool, true, function()
					return "heavy-ok"
				end)):toBe("heavy-ok")
				expect(checks):toBe(3)
				pool.maxWaitSeconds = 1
				pool.admission = CheckPool.pressureGuard(function()
					return { sample = { average = 48, cores = 12 } }
				end, nil, true, { sampleSeconds = 0 })
				local ok, err = pcall(CheckPool.withSlot, pool, false, function()
					return "blocked"
				end)
				expect(ok):toBe(false)
				expect(string.find(tostring(err), "admission blocked", 1, true) ~= nil):toBe(true)
			end)
		end
	)

	test.it("caches pressure probes across rapid polls and waives admission after patienceSeconds", function()
		fixture(function(pool)
			local clockNow = 100
			local probes = 0
			local holds: { string } = {}
			local waives: { string } = {}
			local busy = true
			pool.clock = function()
				return clockNow
			end
			pool.waitForSlot = function(seconds: number)
				clockNow += seconds
			end
			pool.admission = CheckPool.pressureGuard(
				function()
					probes += 1
					return if busy
						then { sample = { average = 30, cores = 12 } }
						else { sample = { average = 6, cores = 12 } }
				end,
				nil,
				false,
				{
					sampleSeconds = 5,
					patienceSeconds = 10,
					clock = function()
						return clockNow
					end,
					onHold = function(reason: string)
						table.insert(holds, reason)
					end,
					onWaive = function(reason: string, waited: number)
						table.insert(waives, ("%d:%s"):format(waited, reason))
					end,
				}
			)
			expect(CheckPool.withSlot(pool, true, function()
				return "waived-ok"
			end)):toBe("waived-ok")
			expect(clockNow):toBe(110)
			expect(probes):toBe(3)
			expect(#holds):toBe(1)
			expect(#waives):toBe(1)
			expect(string.find(waives[1], "^10:load 30.00") ~= nil):toBe(true)
			busy = false
			clockNow += 5
			expect(CheckPool.withSlot(pool, true, function()
				return "clear-ok"
			end)):toBe("clear-ok")
			expect(probes):toBe(4)
		end)
	end)
end
