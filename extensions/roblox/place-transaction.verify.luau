--!strict

local Bdd = require("@verify/src/bdd")
local Candidate = require("../../tools/lib/release-candidate")
local Journal = require("../../tools/lib/release-journal")
local Publication = require("./place-publication")
local Transaction = require("./place-transaction")
local Verify = require("@verify/src/core")

local SETTLE = 60
local COMMIT = string.rep("a", 40)

type Live = { bytes: string, version: number, updated: number, uploads: { string } }
type World = {
	files: { [string]: string },
	live: { [string]: Live },
	now: number,
	step: number,
	crashAt: number?,
	fault: ((placeId: string) -> string?)?,
	unreadable: boolean?,
	store: Journal.Store,
	host: Transaction.Host,
}

local function digest(bytes: string): string
	return "sum-" .. bytes
end

local function world(): World
	local at: World
	local function effect(change: () -> ())
		for phase = 1, 2 do
			at.step += 1
			if at.step == at.crashAt then
				coroutine.yield()
			end
			if phase == 1 then
				change()
			end
		end
	end
	local store: Journal.Store = {
		read = function(path)
			return at.files[path]
		end,
		write = function(path, bytes)
			effect(function()
				at.files[path] = bytes
			end)
		end,
	}
	local function place(placeId: string): Live
		local found = at.live[placeId]
		if not found then
			found = { bytes = "old", version = 6, updated = 1, uploads = {} }
			at.live[placeId] = found
		end
		return found
	end
	local server: Publication.Host = {
		readPlace = function(_: string, universeId: string, placeId: string): unknown
			if at.unreadable then
				return nil
			end
			return {
				path = "universes/" .. universeId .. "/places/" .. placeId,
				root = placeId == "1",
				updateTime = "t" .. place(placeId).updated,
			}
		end,
		publish = function(_: string, _: string, placeId: string, bytes: string): (string, unknown, unknown)
			local live = place(placeId)
			local fault = if at.fault then at.fault(placeId) else nil
			if fault == "refuse" then
				error("refused", 0)
			elseif fault == "lost" then
				error("timeout", 0)
			end
			effect(function()
				live.bytes = bytes
				live.version += 1
				live.updated += 1
				table.insert(live.uploads, bytes)
			end)
			if fault == "timeout" then
				error("timeout", 0)
			elseif fault == "blind" then
				at.unreadable = true
			end
			return tostring(live.version), {}, { status = 200, versionNumber = live.version }
		end,
		preflightRefusal = function(problem)
			return if problem == "refused" then "destination_preflight_failed" else nil
		end,
		validDestination = function()
			return true
		end,
		describeFailure = tostring,
	}
	local host: Transaction.Host = {
		key = function(): string?
			return "key"
		end,
		now = function()
			return at.now
		end,
		place = server,
	}
	local created: World = { files = {}, live = {}, now = 1000, step = 0, store = store, host = host }
	at = created
	return created
end

local function plan(id: string, bytes: string, candidate: Candidate.Candidate?): Transaction.Plan
	return {
		id = id,
		commit = COMMIT,
		candidate = candidate,
		places = {
			{ name = "lobby", universeId = "9", placeId = "1", root = true, artifact = bytes .. "-lobby" },
			{ name = "arena", universeId = "9", placeId = "2", root = false, artifact = bytes .. "-arena" },
			{ name = "shop", universeId = "9", placeId = "3", root = false, artifact = bytes .. "-shop" },
		},
	}
end

local function open(at: World, unknown: ("hold" | "republish")?)
	return Transaction.new(
		{ name = "release", directory = "journal", settleSeconds = SETTLE, unknownVersion = unknown },
		at.store,
		digest
	)
end

local function release(at: World, id: string, unknown: ("hold" | "republish")?): Transaction.Outcome
	local transaction = open(at, unknown)
	local problem = transaction.prepare(plan(id, id))
	return if problem then { ok = false, reason = problem, versions = {} } else transaction.run(id, at.host)
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("a transaction of several places", function()
		test.it("publishes every place once and answers a repeated run from its records", function()
			local at = world()
			local transaction = open(at)
			expect(transaction.state("one").status):toBe("missing")
			expect(transaction.prepare(plan("one", "one"))):toBeNil()
			expect(transaction.state("one").status):toBe("prepared")
			expect(transaction.run("one", at.host)):toEqual({
				ok = true,
				reason = "published",
				versions = { lobby = "7", arena = "7", shop = "7" },
			})
			local steps = at.step
			expect(transaction.run("one", at.host).ok):toBe(true)
			expect(at.step):toBe(steps)
			expect(transaction.state("one")):toEqual({
				status = "published",
				current = true,
				places = {
					{ name = "lobby", status = "published", attempt = 1, version = "7" },
					{ name = "arena", status = "published", attempt = 1, version = "7" },
					{ name = "shop", status = "published", attempt = 1, version = "7" },
				},
			})
		end)

		test.it("finishes after a crash before or after any write or upload", function()
			local complete = world()
			assert(release(complete, "one").ok)
			expect(complete.step):toBe(36)
			local repeated = 0
			for step = 1, complete.step do
				local at = world()
				at.crashAt = step
				local crashed = coroutine.create(function()
					release(at, "one")
				end)
				assert(coroutine.resume(crashed))
				assert(coroutine.status(crashed) == "suspended", "the release did not reach step " .. step)
				at.crashAt = nil

				local transaction = open(at)
				local before = transaction.state("one")
				local uncertain: string? = nil
				for index, place in before.places do
					local uploads = #(at.live[tostring(index)] or { uploads = {} }).uploads
					if place.status == "published" then
						expect(uploads):toBe(1)
					elseif place.status == "uncertain" then
						expect(uncertain):toBeNil()
						uncertain = place.name
					else
						expect(uploads):toBe(0)
					end
				end
				if uncertain then
					expect(before.status):toBe("uncertain")
				end
				if before.status == "published" then
					expect(#at.live["3"].uploads):toBe(1)
				end

				at.now += SETTLE
				local outcome = release(at, "one", "republish")
				expect(outcome.reason):toBe("published")
				expect(transaction.state("one").status):toBe("published")
				for _, name in { "lobby", "arena", "shop" } do
					local live = at.live[if name == "lobby" then "1" elseif name == "arena" then "2" else "3"]
					expect(live.bytes):toBe("one-" .. name)
					if #live.uploads > 1 then
						expect(name):toBe(uncertain)
						expect(#live.uploads):toBe(2)
						repeated += 1
					end
				end
			end
			expect(repeated > 0):toBe(true)
		end)

		test.it("waits for an unanswered upload to settle before it tries again", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "2" then "lost" else nil
			end
			local first = release(at, "one")
			expect(first.reason):toBe("publish_ambiguous")
			expect(first.place):toBe("arena")
			expect(first.versions):toEqual({ lobby = "7" })
			at.fault = nil
			at.now += SETTLE - 10
			expect(release(at, "one").reason):toBe("publish_unsettled:10s")
			expect(open(at).state("one").status):toBe("uncertain")
			expect(at.live["3"]):toBeNil()
			at.now += 10
			expect(release(at, "one").ok):toBe(true)
			expect(#at.live["1"].uploads):toBe(1)
			expect(#at.live["2"].uploads):toBe(1)
		end)

		test.it("holds a landed upload whose version is unknown unless the policy publishes it again", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "1" then "timeout" else nil
			end
			expect(release(at, "one").reason):toBe("publish_ambiguous")
			at.fault = nil
			for _ = 1, 2 do
				local held = release(at, "one")
				expect(held.reason):toBe("published_unknown_version")
				expect(held.place):toBe("lobby")
			end
			expect(#at.live["1"].uploads):toBe(1)
			local outcome = release(at, "one", "republish")
			expect(outcome.versions):toEqual({ lobby = "8", arena = "7", shop = "7" })
		end)

		test.it("completes a lost final read without another upload", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "3" then "blind" else nil
			end
			expect(release(at, "one").reason):toBe("readback_unavailable")
			expect(open(at).state("one").places[3].status):toBe("unread")
			at.fault = nil
			at.unreadable = false
			expect(release(at, "one").versions):toEqual({ lobby = "7", arena = "7", shop = "7" })
			expect(#at.live["3"].uploads):toBe(1)
		end)

		test.it("retries a refused upload at once and checks every place before the first upload", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "1" then "refuse" else nil
			end
			expect(release(at, "one").reason):toBe("destination_preflight_failed")
			expect(open(at).state("one").status):toBe("prepared")
			at.fault = nil
			at.files["journal/shop.one.rbxl"] = "damaged"
			local damaged = open(at).run("one", at.host)
			expect(damaged.reason):toBe("transaction_payload_changed")
			expect(damaged.place):toBe("shop")
			at.host.key = function(place)
				return if place == "arena" then nil else "key"
			end
			expect(release(at, "one").reason):toBe("credential_missing")
			expect(at.live["1"].uploads):toEqual({})
			at.host.key = function()
				return "key"
			end
			expect(release(at, "one").ok):toBe(true)
		end)

		test.it("lets a newer transaction take over, and never lets the older one publish again", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "2" then "lost" else nil
			end
			expect(release(at, "one").ok):toBe(false)
			at.fault = nil
			local blocked = release(at, "two")
			expect(blocked.reason):toBe(("publish_unsettled:%ds"):format(SETTLE))
			expect(blocked.place):toBe("arena")
			at.now += SETTLE
			expect(release(at, "two").ok):toBe(true)
			expect(at.live["2"].bytes):toBe("two-arena")
			expect(open(at).run("one", at.host).reason):toBe("transaction_superseded:two")
			expect(release(at, "one").reason):toBe("transaction_superseded:two")
			expect(open(at).state("one").current):toBe(false)
			expect(at.live["1"].bytes):toBe("two-lobby")
		end)

		test.it("refuses changed bytes, invalid plans and damaged records", function()
			local at = world()
			local transaction = open(at)
			expect(transaction.run("one", at.host).reason):toBe("transaction_missing")
			expect(transaction.prepare(plan("one", "one"))):toBeNil()
			expect(transaction.prepare(plan("one", "other"))):toBe("transaction_binding_conflict")
			expect(at.files["journal/lobby.one.rbxl"]):toBe("one-lobby")
			expect(transaction.prepare(plan("a/b", "one"))):toBe("transaction_id_invalid")
			expect(transaction.prepare({ id = "x", commit = COMMIT, places = {} })):toBe("transaction_empty")
			local twice = plan("x", "x")
			twice.places[2].placeId = "1"
			expect(transaction.prepare(twice)):toBe("transaction_place_duplicate:arena")
			twice.places[2].name = "release"
			expect(transaction.prepare(twice)):toBe("transaction_place_name_invalid:release")
			at.files["journal/release.one.transaction.json"] = '{"commit":"a","count":3,"places":[]}'
			local ok, problem = pcall(transaction.state, "one")
			expect(ok):toBe(false)
			expect(tostring(problem)):toContain("journal/release.one.transaction.json")
		end)

		test.it("checks the frozen checkout once before the first upload and once after the last", function()
			local at = world()
			local head, reads = COMMIT, 0
			local reader: Candidate.Reader = {
				commit = function()
					reads += 1
					return head
				end,
				clean = function()
					return true
				end,
				digest = digest,
			}
			local candidate = assert(Candidate.freeze(reader, { "build/lobby.rbxl" }))
			at.host.checkout = reader
			local transaction = open(at)
			expect(transaction.prepare(plan("one", "one", candidate))):toBeNil()
			head = "moved"
			expect(transaction.run("one", at.host).reason):toBe("candidate_commit_changed:moved")
			expect(at.live["1"]):toBeNil()

			head, reads = COMMIT, 0
			at.fault = function(placeId)
				if placeId == "3" then
					head = "moved"
				end
				return nil
			end
			expect(transaction.run("one", at.host).reason):toBe("candidate_commit_changed:moved")
			expect(reads):toBe(2)
			expect(transaction.state("one").status):toBe("uploaded")
			head = COMMIT
			expect(transaction.run("one", at.host).ok):toBe(true)
			expect(reads):toBe(3)
			expect(#at.live["3"].uploads):toBe(1)
		end)
	end)
end
