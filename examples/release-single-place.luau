--!strict

local json = require("@std/json")
local PlacePublication = require("../extensions/roblox/place-publication")
local ReleaseJournal = require("../tools/lib/release-journal")
local ReleaseOutcome = require("../tools/lib/release-outcome")
local ReleasePlan = require("../tools/lib/release-plan")
local ReleaseVerdict = require("../tools/lib/release-verdict")

local COMMIT = string.rep("d", 40)
local TARGET = "lobby"
local UNIVERSE, PLACE = "1001", "2001"
local CANONICAL = "journal/" .. TARGET .. ".json"
local UNPROVEN_LIMIT = 1
local SLOW_AFTER_SECONDS = 20

local files: { [string]: string } = {}
local store: ReleaseJournal.Store = {
	read = function(path: string): string?
		return files[path]
	end,
	write = function(path: string, bytes: string)
		files[path] = bytes
	end,
}
local function digest(bytes: string): string
	return ("%08x"):format(#bytes)
end

local plan = assert(ReleasePlan.create({
	commit = COMMIT,
	summary = "Shorter first join",
	ships = { "join handshake" },
	gates = { { name = "checks", required = true }, { name = "scenario-proof", required = true } },
	destinations = { { name = TARGET, universeId = UNIVERSE, placeId = PLACE } },
	createdAt = 1000,
}))
local planPath = ReleaseJournal.attemptPath(CANONICAL, COMMIT, "plan")
print("plan written:", planPath, ReleasePlan.write(store, planPath, plan) or "ok")
print("plan rewritten unchanged:", ReleasePlan.write(store, planPath, plan) or "ok")

print("admit before the gates:", ReleasePlan.problem(plan, nil, TARGET))
local results = ReleasePlan.gate(plan, nil, "checks", true, "all specifications passed")
results = ReleasePlan.gate(plan, results, "scenario-proof", true, "frames reviewed")
print("admit after the gates:", ReleasePlan.problem(plan, results, TARGET) or "admitted")

local ledger = ReleaseOutcome.record(nil, "40", { result = "pass", value = 9 })
print("earlier outcomes:", ReleaseOutcome.refusal(ledger, UNPROVEN_LIMIT, plan.summary) or "admitted")

local function receipt(status: string, reason: string?, version: string?): string
	return json.serialize({
		target = TARGET,
		commit = COMMIT,
		universeId = UNIVERSE,
		placeId = PLACE,
		status = status,
		reason = reason,
		placeVersionId = version,
	})
end
local pendingPath = ReleaseJournal.attemptPath(CANONICAL, COMMIT, "pending")
print("intent written:", pendingPath, ReleaseJournal.writeOnce(store, pendingPath, receipt("PENDING")) or "ok")

local status, reason, fields, version = PlacePublication.run({
	key = "",
	universeId = UNIVERSE,
	placeId = PLACE,
	root = true,
	artifact = "place bytes",
}, {
	readPlace = function(_, universeId: string, placeId: string): unknown
		return { path = "universes/" .. universeId .. "/places/" .. placeId, root = true }
	end,
	publish = function(_, universeId: string): (string, unknown, unknown)
		return "41", { universeId = universeId }, { status = 200, versionNumber = 41 }
	end,
	preflightRefusal = function(): string?
		return nil
	end,
	validDestination = function(): boolean
		return true
	end,
	describeFailure = tostring,
})
print("publication:", status, reason, version)
local evidence: { string } = {}
for name in fields do
	table.insert(evidence, name)
end
table.sort(evidence)
print("evidence fields:", table.concat(evidence, ", "))

local immutable, problem =
	ReleaseJournal.record(store, CANONICAL, COMMIT, status, receipt(status, reason, version), false, digest)
print("journal record:", immutable or problem)
print("current record matches:", files[CANONICAL] == files[assert(immutable)])

local published = assert(version)
ledger = ReleaseOutcome.record(ledger, published, { result = "unproven" })
print("outcome after publish:", (ledger:gsub("\t", " "):gsub("\n", "; ")))
print("next release while unproven:", ReleaseOutcome.refusal(ledger, UNPROVEN_LIMIT, "New search"))
print("repair while unproven:", ReleaseOutcome.refusal(ledger, UNPROVEN_LIMIT, "Fix: join handshake") or "admitted")

local release: ReleaseVerdict.Release = { target = TARGET, version = published, commit = COMMIT }
local required = { "boot", "join" }
local verdict: ReleaseVerdict.Verdict = {
	state = "running",
	ok = false,
	target = TARGET,
	version = published,
	commit = COMMIT,
	checks = { { name = "boot", ok = true, detail = "ready" } },
}
print("verdict while running:", ReleaseVerdict(release, verdict, required))
verdict.state = "done"
verdict.ok = true
print("verdict missing a check:", ReleaseVerdict(release, verdict, required))
table.insert(verdict.checks, { name = "join", ok = true, detail = "user could act" })
print("verdict complete:", ReleaseVerdict(release, verdict, required) or "passed")

local measured = 12
local result = ReleaseOutcome.classify(measured, SLOW_AFTER_SECONDS)
ledger = ReleaseOutcome.record(ledger, published, { result = result, value = measured })
print("outcome after the probe:", (ledger:gsub("\t", " "):gsub("\n", "; ")))
print("next release:", ReleaseOutcome.refusal(ledger, UNPROVEN_LIMIT, "New search") or "admitted")

local paths: { string } = {}
for path in files do
	table.insert(paths, path)
end
table.sort(paths)
for _, path in paths do
	print("journal file:", path)
end
assert(status == "PUBLISHED" and result == "pass", "the example release must finish proven")
