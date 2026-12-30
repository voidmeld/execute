--!strict
local task = require("@std/task")
local HostLoad = require("./host-load")
local Lock = require("./land-lock")
local OpsSlots = require("./ops-slots")
local PathText = require("../../extensions/luau/path-text")
local CheckPool = {}
CheckPool.DEFAULT_TOTAL = 4
CheckPool.DEFAULT_HEAVY = 2
CheckPool.DEFAULT_SAMPLE_SECONDS = 5
export type Limits = { total: number, heavy: number, jobs: number }
export type LimitOptions =
	{ total: string?, heavy: string?, jobs: string?, defaultTotal: number?, defaultHeavy: number? }
export type Admission = (heavy: boolean) -> string?
export type PressureGuardOptions = {
	sampleSeconds: number?,
	patienceSeconds: number?,
	clock: (() -> number)?,
	onHold: ((string) -> ())?,
	onWaive: ((string, number) -> ())?,
}
export type Pool = {
	directory: string,
	limits: Limits?,
	priority: boolean?,
	shard: string?,
	identity: Lock.Identity?,
	waitForSlot: ((number) -> ())?,
	admission: Admission?,
	maxWaitSeconds: number?,
	clock: (() -> number)?,
}
export type Job = { id: string, heavy: boolean?, run: () -> () }
export type Failure = { id: string, detail: string, seconds: number }
export type Finished = { id: string, heavy: boolean, passed: boolean, seconds: number, detail: string? }
export type RunOptions = { failFast: boolean?, onFinish: ((Finished) -> ())? }
export type Outcome = { passed: { string }, failed: { Failure }, durations: { [string]: number } }
export type PassPlan = { read hits: { string }, read pending: { string }, read passed: (completed: { string }) -> () }
export type Reuse = { run: { string }, reused: { string }, record: (passed: { string }) -> () }
local function finite(value: number?, name: string)
	assert(value == nil or (value >= 0 and value < math.huge), name .. " must be finite and non-negative")
end
function CheckPool.limits(options: LimitOptions?): Limits
	local opts: LimitOptions = options or {}
	local total = OpsSlots.limit(opts.total, opts.defaultTotal or CheckPool.DEFAULT_TOTAL)
	return {
		total = total,
		heavy = math.min(total, OpsSlots.limit(opts.heavy, opts.defaultHeavy or CheckPool.DEFAULT_HEAVY)),
		jobs = math.min(total, OpsSlots.limit(opts.jobs, total)),
	}
end
function CheckPool.pressureGuard(
	probe: () -> HostLoad.Pressure,
	limits: HostLoad.PressureLimits?,
	gateLight: boolean?,
	options: PressureGuardOptions?
): Admission
	local opts: PressureGuardOptions = options or {}
	local sampleSeconds = if opts.sampleSeconds ~= nil then opts.sampleSeconds else CheckPool.DEFAULT_SAMPLE_SECONDS
	finite(sampleSeconds, "pressureGuard sampleSeconds")
	local patience = opts.patienceSeconds
	finite(patience, "pressureGuard patienceSeconds")
	local now = opts.clock or os.clock
	local sampledAt: number? = nil
	local sampledPressure: HostLoad.Pressure? = nil
	local since: number? = nil
	local waived = false
	return function(heavy: boolean): string?
		if not heavy and gateLight ~= true then
			return nil
		end
		local currentTime = now()
		local pressure = sampledPressure
		if pressure == nil or sampleSeconds == 0 or sampledAt == nil or currentTime - sampledAt >= sampleSeconds then
			pressure = probe()
			sampledPressure = pressure
			sampledAt = currentTime
		end
		local reason = HostLoad.overloaded(assert(pressure), limits)
		if reason == nil then
			since = nil
			waived = false
			return nil
		end
		local holdStart: number = if since ~= nil then since else currentTime
		if since == nil then
			since = holdStart
			if opts.onHold then
				opts.onHold(reason)
			end
		end
		if patience ~= nil then
			local waited = math.max(0, currentTime - holdStart)
			if waited >= patience then
				if not waived then
					waived = true
					if opts.onWaive then
						opts.onWaive(reason, waited)
					end
				end
				return nil
			end
		end
		return reason
	end
end
local function waitForAdmission(pool: Pool, heavy: boolean)
	local admission = pool.admission
	if not admission then
		return
	end
	local now = pool.clock or os.clock
	local started = now()
	while true do
		local reason = admission(heavy)
		if not reason then
			return
		end
		local waited = math.max(0, now() - started)
		if pool.maxWaitSeconds ~= nil and waited >= pool.maxWaitSeconds then
			error(("check-pool admission blocked after %.0fs: %s"):format(waited, reason), 0)
		end
		if pool.waitForSlot then
			pool.waitForSlot(0.5)
		else
			task.wait(0.5)
		end
	end
end
function CheckPool.withSlot<T>(pool: Pool, heavy: boolean, work: () -> T): T
	local limits, prio, shard = pool.limits or CheckPool.limits(), pool.priority == true, pool.shard or "check"
	waitForAdmission(pool, heavy)
	local function hold(tier: string, count: number, cb: () -> T): T
		return OpsSlots.withChannel(pool.directory, tier, count, prio, cb, shard, pool.identity, pool.waitForSlot)
	end
	local function total(): T
		return hold("total", limits.total, work)
	end
	return if heavy then hold("heavy", limits.heavy, total) else total()
end
function CheckPool.run(pool: Pool, phases: { { Job } }, options: RunOptions?): Outcome
	local limits = pool.limits or CheckPool.limits()
	OpsSlots.limit(nil, limits.jobs)
	OpsSlots.limit(nil, limits.heavy)
	local outcome: Outcome = { passed = {}, failed = {}, durations = {} }
	local onFinish = if options then options.onFinish else nil
	local stop = false
	local reportError: string? = nil
	local failFast = not options or options.failFast ~= false
	local function execute(job: Job)
		local seconds = 0
		local ok, problem = pcall(CheckPool.withSlot, pool, job.heavy == true, function()
			if stop then
				return false
			end
			local start = os.clock()
			local passed, detail = pcall(job.run)
			seconds = os.clock() - start
			if not passed then
				if failFast then
					stop = true
				end
				error(detail, 0)
			end
			return true
		end)
		if ok and not problem then
			return
		end
		local detail = if ok then nil else tostring(problem)
		outcome.durations[job.id] = seconds
		if ok then
			table.insert(outcome.passed, job.id)
		else
			if failFast then
				stop = true
			end
			table.insert(outcome.failed, { id = job.id, detail = tostring(problem), seconds = seconds })
		end
		if onFinish then
			local reported, err = pcall(
				onFinish,
				{ id = job.id, heavy = job.heavy == true, passed = ok, seconds = seconds, detail = detail }
			)
			if not reported then
				reportError = reportError or tostring(err)
				stop = true
			end
		end
	end
	for _, phase in phases do
		local light: { number }, heavy: { number } = {}, {}
		for i, job in phase do
			table.insert(if job.heavy then heavy else light, i)
		end
		local nextLight, nextHeavy, running, activeHeavy = 1, 1, 0, 0
		while running > 0 or (not stop and (light[nextLight] or heavy[nextHeavy])) do
			while not stop and running < limits.jobs do
				local a, b = light[nextLight], if activeHeavy < limits.heavy then heavy[nextHeavy] else nil
				if not a and not b then
					break
				end
				local useHeavy = b and (not a or b < a)
				local job = phase[if useHeavy then assert(b) else a]
				if useHeavy then
					nextHeavy += 1
				else
					nextLight += 1
				end
				running += 1
				if job.heavy then
					activeHeavy += 1
				end
				task.spawn(function()
					execute(job)
					if job.heavy then
						activeHeavy -= 1
					end
					running -= 1
				end)
			end
			if running > 0 then
				task.wait(0.005)
			end
		end
		if reportError then
			error(reportError, 0)
		end
		if stop then
			break
		end
	end
	return outcome
end
function CheckPool.reuse(
	targets: { string },
	lookup: (eligible: { string }) -> PassPlan,
	eligible: ((target: string) -> boolean)?
): Reuse
	local names: { string } = {}
	local allowed: { [string]: boolean } = {}
	for _, name in targets do
		if not eligible or eligible(name) then
			allowed[name] = true
			table.insert(names, name)
		end
	end
	if #names == 0 then
		return { run = table.clone(targets), reused = {}, record = function() end }
	end
	local plan = lookup(names)
	local hits = PathText.set(plan.hits)
	local pending = PathText.set(plan.pending)
	local run, reused = {}, {}
	for _, name in targets do
		table.insert(if allowed[name] and hits[name] then reused else run, name)
	end
	local function record(passed: { string })
		local completed = {}
		for _, name in passed do
			if allowed[name] and pending[name] and not hits[name] then
				table.insert(completed, name)
			end
		end
		if #completed > 0 then
			plan.passed(completed)
		end
	end
	return { run = run, reused = reused, record = record }
end
function CheckPool.orderByWeight(jobs: { Job }, weights: { [string]: number }, fastThreshold: number?): { Job }
	local threshold = if fastThreshold ~= nil then fastThreshold else 5
	finite(threshold, "fastThreshold")
	local order: { number } = {}
	for i = 1, #jobs do
		order[i] = i
	end
	table.sort(order, function(ai: number, bi: number): boolean
		local aw, bw = weights[jobs[ai].id], weights[jobs[bi].id]
		local af = aw ~= nil and aw == aw and aw <= threshold
		local bf = bw ~= nil and bw == bw and bw <= threshold
		if af ~= bf then
			return af
		elseif af then
			return if aw == bw then ai < bi else (aw or 0) < (bw or 0)
		end
		local av = if aw ~= nil and aw == aw then aw else -1
		local bv = if bw ~= nil and bw == bw then bw else -1
		return if av == bv then ai < bi else av > bv
	end)
	local ordered: { Job } = {}
	for _, i in order do
		table.insert(ordered, jobs[i])
	end
	return ordered
end
return CheckPool
