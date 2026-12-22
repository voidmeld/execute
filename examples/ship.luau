--!strict

local Command = require("../tools/lib/command-result")
local fs = require("@std/fs")
local json = require("@std/json")
local process = require("@std/process")
local PlacePublication = require("../extensions/roblox/place-publication")
local PublishSmoke = require("../extensions/roblox/publish-smoke")
local PublishTargets = require("../extensions/roblox/publish-targets")
local LaneProcess = require("../tools/lib/lane-process")
local PhaseTiming = require("../tools/lib/phase-timing")
local Promotion = require("../tools/lib/promotion")
local ReleaseJournal = require("../tools/lib/release-journal")
local ReleasePlan = require("../tools/lib/release-plan")

local SOURCE = string.rep("c", 40)
local UNPROVEN_LIMIT = 1
local SLOW_AFTER_SECONDS = 20

local child = process.args[2] == "stage"
local root = if child then assert(process.args[4]) else ".lute/tmp/ship-example-" .. tostring(process.pid())
local beatPath = root .. "/beat"

local now = 1000
local function spend(seconds: number)
	now += seconds
end

local store: ReleaseJournal.Store = {
	read = function(path: string): string?
		local file = root .. "/" .. path
		return if fs.exists(file) then fs.readFileToString(file) else nil
	end,
	write = function(path: string, bytes: string)
		local file = root .. "/" .. path
		fs.createDirectory(assert(file:match("^(.*)/")), { makeParents = true })
		fs.writeStringToFile(file, bytes)
	end,
}

local targets = assert(PublishTargets.matrix({
	{ name = "staging", universeId = "1001", placeId = "2001", project = "default.project.json" },
	{ name = "production", universeId = "1002", placeId = "2002", project = "default.project.json" },
}))

local function publish(target: PublishTargets.Target): (string, string, string?)
	local canonical = "journal/" .. target.name .. ".json"
	local function receipt(status: string, reason: string?, fields: { [string]: unknown }?): string
		return json.serialize({
			target = target.name,
			commit = SOURCE,
			status = status,
			reason = reason,
			placeVersionId = if fields and type(fields.placeVersionId) == "string" then fields.placeVersionId else nil,
		})
	end
	local pending = ReleaseJournal.attemptPath(canonical, SOURCE, "pending")
	assert(ReleaseJournal.writeOnce(store, pending, receipt("PENDING")) == nil, "write intent before the upload")
	local status, reason, fields, version = PlacePublication.run({
		key = "",
		universeId = target.universeId,
		placeId = target.placeId,
		root = true,
		artifact = assert(store.read(target.output), "build the target before publishing it"),
	}, {
		readPlace = function(_, universeId: string, placeId: string): unknown
			return { path = "universes/" .. universeId .. "/places/" .. placeId, root = true }
		end,
		publish = function(): (string, unknown, unknown)
			return "41", { universeId = target.universeId }, { status = 200, versionNumber = 41 }
		end,
		preflightRefusal = function(): string?
			return nil
		end,
		validDestination = function(): boolean
			return true
		end,
		describeFailure = tostring,
	})
	local path, problem =
		ReleaseJournal.record(store, canonical, SOURCE, status, receipt(status, reason, fields), false, tostring)
	assert(path, problem)
	return status, reason, version
end

local function beat(phase: string, budget: number)
	local line = Promotion.encodeBeat({ pid = process.pid(), at = os.time(), phase = phase, budget = budget })
	fs.writeStringToFile(assert(process.env.SHIP_BEAT), line)
end

if child then
	local selected = assert(PublishTargets.select(targets, { process.args[3] }))
	beat("publish " .. selected[1].name, 120)
	local unsettled = PublishTargets.settled(PublishTargets.each(selected, publish))
	print(if unsettled then unsettled.status .. " " .. unsettled.reason else "published " .. selected[1].name)
	process.exit(if unsettled then 1 else 0)
end

local timer = PhaseTiming.new({
	clock = function(): number
		return now
	end,
	log = print,
})

local channels: { string } = {}
local destinations: { ReleasePlan.Destination } = {}
for _, target in targets do
	table.insert(channels, target.name)
	table.insert(destinations, {
		name = target.name,
		universeId = target.universeId,
		placeId = target.placeId,
		channel = target.name,
	})
end

local plan = assert(ReleasePlan.create({
	commit = SOURCE,
	summary = "Shorter first join",
	ships = { "join handshake", "lobby lighting" },
	gates = {
		{ name = "build", required = true },
		{ name = "checks", required = true },
		{ name = "scenario-proof", required = true },
		{ name = "lint", required = false },
	},
	destinations = destinations,
	createdAt = now,
}))
assert(ReleasePlan.write(store, "journal/plan." .. SOURCE .. ".json", plan) == nil, "the plan must be written first")
for _, line in ReleasePlan.lines(plan) do
	print(line)
end

local results: ReleasePlan.Results = {}
local function gate(name: string, passed: boolean, detail: string)
	local next, problem = ReleasePlan.gate(plan, results, name, passed, detail)
	assert(problem == nil, problem)
	results = next
end

local builds = timer.run("build", function(): { PublishTargets.Build }
	return PublishTargets.build(targets, function(command: { string }): PublishTargets.CommandResult
		spend(6)
		store.write(command[5], "place built from " .. command[3])
		return { exitcode = 0, stdout = "", stderr = "" }
	end)
end)
local built = true
for _, build in builds do
	built = built and build.ok
	print("build", build.target.name, build.detail)
end
gate("build", built, ("%d targets"):format(#builds))

timer.run("checks", function()
	spend(14)
end)
gate("checks", true, "all specifications passed")

timer.run("scenario proof", function()
	spend(31)
end)
gate("scenario-proof", true, "frames and clips reviewed")

local versions: { [string]: string } = {}
local ledger: string? = nil

local function probe(target: PublishTargets.Target, version: string): PublishSmoke.Reading
	spend(if target.name == "staging" then 12 else 8)
	return {
		ok = true,
		value = if target.name == "staging" then 12 else 8,
		detail = "user could act on version " .. version,
	}
end

local environment = table.clone(process.env)
environment.SHIP_BEAT = beatPath
local supervision: Promotion.Supervision = {
	stopPath = root .. "/stop",
	beatPath = beatPath,
	pidPath = root .. "/stage.pid",
	budget = 300,
	env = environment,
	timeout = 3600,
	terminate = true,
	capture = true,
	run = function(command: { string }, options: process.ProcessRunOptions): Promotion.Result
		return process.run(command, options)
	end,
	killTree = LaneProcess.killTree,
	onStall = function(pid: number)
		print("the stage went silent; process tree:", #LaneProcess.processes(pid))
	end,
	interrupted = function()
		print("the stage may still be running; read the journal before retrying")
	end,
}

local function stage(channel: string): Promotion.Outcome
	local selected = assert(PublishTargets.select(targets, { channel }))
	local result, stalled = timer.run("publish " .. channel, function(): (Promotion.Result, string?)
		spend(9)
		local command = { tostring(process.execPath()), "run", process.args[1], "stage", channel, root }
		return Promotion.supervise(command, supervision)
	end)
	if stalled or not Command.passed(result) then
		return { ok = false, lines = { ("%s HOLD %s %s"):format(channel, stalled or "stage_failed", result.stderr) } }
	end
	print("stage said:", (result.stdout:gsub("%s+$", "")))
	for _, target in selected do
		local record = json.asObject(json.deserialize(assert(store.read("journal/" .. target.name .. ".json"))))
		versions[target.name] = tostring(assert(record).placeVersionId)
	end
	local outcomes = timer.run("smoke " .. channel, function(): { PublishSmoke.Outcome }
		return PublishSmoke.all(selected, versions, probe, {
			clock = function(): number
				return now
			end,
			slowAfter = SLOW_AFTER_SECONDS,
			timeoutSeconds = 60,
		})
	end)
	local lines: { string } = {}
	for _, outcome in outcomes do
		ledger = PublishSmoke.record(ledger, outcome)
		table.insert(
			lines,
			("%s %s in %ds: %s"):format(outcome.release, outcome.result, outcome.seconds, outcome.detail)
		)
	end
	return { ok = true, lines = lines }
end

local outcome = Promotion.sequence({
	channels = channels,
	source = SOURCE,
	commit = function(value: string): boolean
		return value == plan.commit
	end,
	primary = function(): boolean
		return true
	end,
	dirty = function(): boolean
		return false
	end,
	head = function(): string
		return SOURCE
	end,
	remote = function(): (string?, string?)
		return SOURCE, nil
	end,
	stage = stage,
	published = function(channel: string): boolean
		local canonical = "journal/" .. channel .. ".json"
		local recorded = store.read(ReleaseJournal.attemptPath(canonical, SOURCE, "published"))
		return recorded ~= nil and recorded == store.read(canonical)
	end,
	admit = function(channel: string): string?
		local earlier: { string } = {}
		for _, name in channels do
			if name == channel then
				break
			end
			table.insert(earlier, name)
		end
		return ReleasePlan.problem(plan, results, channel)
			or PublishSmoke.refusal(ledger, earlier, UNPROVEN_LIMIT, plan.summary)
	end,
	held = function(channel: string, problem: string, detail: string?): string
		return ("%s HOLD %s %s"):format(channel, problem, detail or "")
	end,
	log = print,
})

for _, line in ReleasePlan.lines(plan, results) do
	print(line)
end
for _, line in outcome.lines do
	print(line)
end
print(timer.summary())
fs.removeDirectory(root, { recursive = true })
assert(outcome.ok, "the example ship must finish")
assert(PublishSmoke.refusal(ledger, channels, UNPROVEN_LIMIT, plan.summary) == nil, "every target must be proven")
