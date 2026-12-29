--!strict
local Temporary = require("@verify/src/checks").temporaryDirectory
local Double = require("./test-double")
local spec = require("./spec")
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

return spec(function(it, expect)
	it("defaults, validates and clamps pool limits", function()
		expect(CheckPool.limits()):toEqual({ total = 4, heavy = 2, jobs = 4 })
		expect(CheckPool.limits({ total = "3", heavy = "5", jobs = "9" })):toEqual({ total = 3, heavy = 3, jobs = 3 })
		expect(CheckPool.limits({ defaultTotal = 6, defaultHeavy = 3, jobs = "2" })):toEqual({
			total = 6,
			heavy = 3,
			jobs = 2,
		})
		local zero: CheckPool.LimitOptions = { jobs = "0" }
		expect((pcall(CheckPool.limits, zero))):toBe(false)
	end)

	it("shares both limits across independent callers without holding total while waiting for heavy", function()
		fixture(function(pool)
			local total, heavy, peak, peakHeavy, done, errors: { string } = 0, 0, 0, 0, 0, {}
			for _, large in { true, true, false, false } do
				task.spawn(function()
					local ok, err = pcall(CheckPool.withSlot, pool, large, function()
						total, heavy = total + 1, heavy + if large then 1 else 0
						peak, peakHeavy = math.max(peak, total), math.max(peakHeavy, heavy)
						task.wait(0.05)
						total, heavy = total - 1, heavy - if large then 1 else 0
						return true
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
			expect({ errors, peak, peakHeavy }):toEqual({ {}, 2, 1 })
		end)
	end)

	it("skips a blocked heavy job and drains each phase before the next", function()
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
			local later: { CheckPool.Job } =
				{ {
					id = "later",
					run = function()
						assert(finished == 3)
					end,
				} }
			local result = CheckPool.run(pool, { jobs, later }, {
				onFinish = function(event)
					assert(event.passed and event.seconds >= 0)
					finished += 1
				end,
			})
			expect({ result.failed, result.passed[4], finished }):toEqual({ {}, "later", 4 })
		end)
	end)

	it("stops queued work by default, supports collecting failures and drains on reporter error", function()
		fixture(function(pool)
			local ran, started, drained = false, false, false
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
			expect({ ran, result.failed[1].detail, result.durations.bad }):toEqual({
				false,
				"broken",
				result.failed[1].seconds,
			})
			expect(CheckPool.run(pool, { { bad }, { nextJob } }, { failFast = false }).passed):toEqual({ "next" })
			nextJob.run = function()
				local deadline = os.clock() + 2
				while not started do
					assert(os.clock() < deadline, "second job did not start")
					task.wait(0.005)
				end
			end
			local slow: CheckPool.Job = {
				id = "slow",
				run = function()
					started = true
					task.wait(0.05)
					drained = true
				end,
			}
			local reportFail: CheckPool.RunOptions = {
				onFinish = function(_event: CheckPool.Finished): ()
					error("report", 0)
				end,
			}
			local ok, err = pcall(CheckPool.run, pool, { { nextJob, slow } }, reportFail)
			expect({ ok, err, drained }):toEqual({ false, "report", true })
		end)
	end)

	it("reaps stale owners in both tiers", function()
		fixture(function(pool)
			pool.limits = { total = 1, heavy = 1, jobs = 1 }
			for _, tier in { "total", "heavy" } do
				local path = pool.directory .. "/" .. tier .. "/slot-1"
				fs.createDirectory(path, { makeParents = true })
				fs.writeStringToFile(path .. "/999999.dead.worker", "")
			end
			expect(CheckPool.withSlot(pool, true, Double.returns(42))):toBe(42)
		end)
	end)

	it("releases both slots and priority markers on failure", function()
		fixture(function(pool)
			pool.priority, pool.shard = true, "worker"
			local ok, err = pcall(CheckPool.withSlot, pool, true, function(): boolean
				error("failed", 0)
			end)
			expect({ ok, err }):toEqual({ false, "failed" })
			for _, tier in { "total", "heavy" } do
				for _, dir in { "slot-1", "priority" } do
					expect(fs.listDirectory(pool.directory .. "/" .. tier .. "/" .. dir)):toEqual({})
				end
			end
		end)
	end)

	it("filters hits and recorded passes and only reuses a clean Git tree", function()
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
		plan.record({ "skip", "other", "a" })
		plan.record({ "b", "other", "skip" })
		expect({ plan.run, plan.reused, recorded }):toEqual({ { "skip", "b" }, { "a", "c" }, { "b" } })
		CheckPool.reuse({ "skip" }, function()
			error("unexpected lookup")
		end, Double.returns(false)).record({ "skip" })
		Temporary.run(Temporary.root(), "pool-cache", function(root)
			local cache = Runner.host(root .. "/.git/passes", "runtime", process.run)
			local git = cache.git(root)
			assert(git({ "init", "--quiet" }))
			assert(
				git({ "-c", "user.name=T", "-c", "user.email=t@e", "commit", "--quiet", "--allow-empty", "-m", "i" })
			)
			local function reuse()
				return CheckPool.reuse({ "test", "lint" }, function(names)
					return Runner.plan(cache, root, names)
				end)
			end
			reuse().record({ "test" })
			local clean = reuse()
			fs.writeStringToFile(root .. "/dirty", "change")
			clean.record({ "lint" })
			local dirtyRun = reuse().run
			fs.remove(root .. "/dirty")
			expect({ clean.reused, dirtyRun, reuse().run }):toEqual({ { "test" }, { "test", "lint" }, { "lint" } })
			return true
		end)
	end)

	it("waits on admission pressure for heavy work, lets light work proceed and fails after maxWaitSeconds", function()
		fixture(function(pool)
			local checks, clockNow = 0, 100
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
			expect({ CheckPool.withSlot(pool, false, Double.returns("light-ok")), checks }):toEqual({ "light-ok", 0 })
			expect({ CheckPool.withSlot(pool, true, Double.returns("heavy-ok")), checks }):toEqual({ "heavy-ok", 3 })
			pool.maxWaitSeconds = 1
			pool.admission = CheckPool.pressureGuard(function()
				return { sample = { average = 48, cores = 12 } }
			end, nil, true, { sampleSeconds = 0 })
			local ok, err = pcall(CheckPool.withSlot, pool, false, Double.returns("blocked"))
			expect({ ok, string.find(tostring(err), "admission blocked", 1, true) ~= nil }):toEqual({ false, true })
			local probes, busy, holds, waives = 0, true, {}, {}
			clockNow, pool.maxWaitSeconds = 100, nil
			local opts: CheckPool.PressureGuardOptions = {
				sampleSeconds = 5,
				patienceSeconds = 10,
				clock = pool.clock,
				onHold = function(reason: string)
					table.insert(holds, reason)
				end,
				onWaive = function(reason: string, waited: number)
					table.insert(waives, ("%d:%s"):format(waited, reason))
				end,
			}
			pool.admission = CheckPool.pressureGuard(function()
				probes += 1
				return { sample = { average = if busy then 30 else 6, cores = 12 } }
			end, nil, false, opts)
			expect(CheckPool.withSlot(pool, true, Double.returns("waived-ok"))):toBe("waived-ok")
			local summary = { clockNow, probes, #holds, #waives, string.find(waives[1], "^10:load 30.00") ~= nil }
			expect(summary):toEqual({ 110, 3, 1, 1, true })
			busy, clockNow = false, clockNow + 5
			expect({ CheckPool.withSlot(pool, true, Double.returns("clear-ok")), probes }):toEqual({ "clear-ok", 4 })
		end)
	end)

	it("orders fast jobs shortest-first before slow jobs longest-first without mutating input", function()
		local function ids(list: { CheckPool.Job }): string
			local out: { string } = {}
			for _, item in list do
				table.insert(out, item.id)
			end
			return table.concat(out, ",")
		end
		local jobs: { CheckPool.Job } = {}
		for _, id in { "s300", "f4", "u1", "m20", "f1a", "f5", "f1b", "u2", "s600" } do
			table.insert(jobs, { id = id, run = function() end })
		end
		local w = { s300 = 300, f4 = 4, m20 = 20, f1a = 1, f5 = 5, f1b = 1, s600 = 600 }
		expect(ids(CheckPool.orderByWeight(jobs, w))):toBe("f1a,f1b,f4,f5,s600,s300,m20,u1,u2")
		expect(ids(CheckPool.orderByWeight(jobs, w, 20))):toBe("f1a,f1b,f4,f5,m20,s600,s300,u1,u2")
		expect(ids(CheckPool.orderByWeight(jobs, w, 0))):toBe("s600,s300,m20,f5,f4,f1a,f1b,u1,u2")
		expect(ids(jobs)):toBe("s300,f4,u1,m20,f1a,f5,f1b,u2,s600")
		expect(pcall(CheckPool.orderByWeight, jobs, w, -1)):toBe(false)
	end)
end)
