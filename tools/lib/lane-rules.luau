--!strict
local LaneHarness = require("./lane-harness")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local Load = require("./host-load")
local Hygiene = require("../../extensions/luau/lane-hygiene")
export type Closing = { pid: number, identity: string? }
export type Models = LaneHarness.Models
export type Efforts = LaneHarness.Efforts
export type NativeHarness = { engine: string, models: Models, efforts: Efforts?, native: true }
export type Harness = LaneHarness.Harness
export type Exhaustion = {
	marker: string,
	untilTime: number,
	previous: number,
	lastExhausted: number,
	recovered: boolean,
}
export type Memory = { availableBytes: number, swapFraction: number, hold: string? }
export type Policy = {
	stateDir: string,
	defaultMode: string?,
	resource: string,
	resourceKeys: ((body: string) -> { string })?,
	slots: () -> number,
	memory: { minimumBytes: number, maximumSwap: number, units: ((body: string) -> number)? }?,
	lightSlots: (() -> number)?,
	helperSlots: ((stateDirectory: string) -> number?)?,
	reportedIdleSeconds: number?,
	reportedIdleChildren: { string }?,
	landingPause: LandingPause?,
	pruneContinuations: ("landed" | "missing")?,
	unreadSeconds: number?,
	unresolvedSeconds: number?,
	landingFirst: boolean?,
	startInterval: number?,
	releaseDir: string?,
	caps: Caps,
	main: string,
	branchPrefix: string,
	extraManagedRoots: { string }?,
	legacyHarness: string?,
	worktreeCommand: (({ string }) -> { string })?,
	objectives: string?,
	grace: number?,
	owners: { roots: { string }, orphanAge: number, markers: string?, nativeClaims: boolean? }?,
	premise: { behind: number }?,
	stall: { waiting: number?, resource: number? }?,
	checkBrief: ((body: string, repo: string) -> string?)?,
	prompt: { skill: string, never: string, neverAddition: string?, headers: { string }? }?,
	setup: { string }?,
	restack: { note: string }?,
	maxBatch: number?,
	maxWaitingLandings: number?,
	relane: { landing: string, hold: string }?,
}
export type LandingPause = { keep: number, spare: { string }? }
export type Caps = { minimum: number, maximum: number, open: number? }
export type Idle = { id: string, message: string }
export type ResourceProcess = { pid: number, age: number, path: string? }
local Queue = {}
local function span(seconds: number): string
	return if seconds % 3600 == 0 then ("%dh"):format(seconds // 3600) else ("%dm"):format(seconds // 60)
end
function Queue.model(models: Models, tier: string): string
	if tier == "light" then
		return models.light
	end
	return if tier == "medium" then models.medium else models.heavy
end
function Queue.effort(efforts: Efforts?, tier: string, chosen: string?): string?
	if chosen then
		return chosen
	end
	if not efforts then
		return nil
	end
	if tier == "light" then
		return efforts.light
	end
	return if tier == "medium" then efforts.medium else efforts.heavy
end
function Queue.secondaries(deps: { secondary: Harness?, secondaries: { Harness }? }): { Harness }
	assert(deps.secondary == nil or deps.secondaries == nil, "give either secondary or secondaries, not both")
	return deps.secondaries or (if deps.secondary then { deps.secondary } else {})
end
function Queue.capRule(caps: Caps): string
	return ("use one cap: <minutes>m or <hours>h between %s and %s%s"):format(
		span(caps.minimum),
		span(caps.maximum),
		if caps.open then ", or cap: none" else ""
	)
end
function Queue.capSeconds(caps: Caps, limit: string): number?
	if limit == "none" then
		return caps.open
	end
	local amount, unit = limit:match("^(%d+)([mh])$")
	local seconds = if amount then assert(tonumber(amount)) * (if unit == "h" then 3600 else 60) else nil
	return if seconds and seconds >= caps.minimum and seconds <= caps.maximum then seconds else nil
end
export type Brief = {
	name: string,
	brief: string,
	resource: boolean,
	cap: number,
	objective: string?,
	rank: number?,
	model: string,
	effort: string?,
}
export type Status = "running" | "reported" | "exited without a report" | "over the cap"
export type Observation = { startedAt: number, reported: boolean, alive: boolean }
export type Run = {
	lane: { name: string, startedAt: number, report: string, pid: number?, status: Status },
	resource: boolean,
	cap: number,
	identity: string?,
	engine: string,
	exhaustedUntil: number?,
	legacy: boolean?,
	requested: boolean?,
}
export type Deps = {
	load: Load.Probe?,
	releaseRunning: (() -> boolean)?,
	bootTime: (() -> number?)?,
	land: LandQueue.Land,
	now: () -> number,
	hygiene: (Hygiene.Config, (string) -> boolean, (string) -> ()) -> (),
	identity: (number) -> string?,
	cpuTime: ((number) -> string?)?,
	tree: ((number) -> { LaneProcess.Entry })?,
	idle: (() -> { Idle })?,
	helpers: (trees: string) -> { [string]: boolean },
	primary: NativeHarness,
	secondary: Harness?,
	secondaries: { Harness }?,
	executable: (string) -> string?,
	run: ({ string }, string) -> string,
	print: (string) -> (),
	memory: (() -> Memory?)?,
	resources: (() -> { ResourceProcess })?,
	resourceInventory: (() -> ({ [string]: boolean }, { [string]: string }))?,
	withExternalClose: ((ResourceProcess, () -> string?) -> string?)?,
	realpath: ((string) -> string?)?,
	signal: ((number, string) -> boolean)?,
	wait: ((number) -> ())?,
	created: ((string) -> number?)?,
	modified: ((string) -> number?)?,
	behind: ((repo: string, revision: string, trunk: string) -> number?)?,
	ahead: ((repo: string, branch: string, trunk: string) -> number?)?,
	revision: ((repo: string, ref: string) -> string?)?,
	stacked: ((repo: string, branch: string, trunk: string, prefix: string) -> { string })?,
	branchCreated: ((repo: string, branch: string) -> number?)?,
}
export type Context = { policy: Policy, repo: string, trees: string, root: string, deps: Deps }
function Queue.classify(lane: Observation, now: number, capSeconds: number): Status
	assert(capSeconds > 0 and capSeconds < math.huge, "expected a positive time cap in seconds")
	if lane.reported then
		return "reported"
	elseif not lane.alive then
		return "exited without a report"
	elseif now - lane.startedAt >= capSeconds then
		return "over the cap"
	end
	return "running"
end
function Queue.dispatchMode(root: string, default: string?): string
	local mode = (Files.readFile(root .. "/dispatch-mode") or default or "delegated"):match("^%s*(%a+)%s*$")
	assert(
		mode == "solo" or mode == "hands" or mode == "delegated",
		"invalid dispatch-mode: set mode solo, hands or delegated"
	)
	return mode
end
function Queue.relaneName(name: string): string
	local number, rest = name:match("^(%d+r*)(%-.+)$")
	return if number and rest then number .. "r" .. rest else name .. "-r"
end
return { api = Queue, span = span }
