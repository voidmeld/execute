--!strict

local Bdd = require("@verify/src/bdd")
local Candidate = require("../../tools/lib/release-candidate")
local Journal = require("../../tools/lib/release-journal")
local Publication = require("./place-publication")
local Transaction = require("./place-transaction")
local Verify = require("@verify/src/core")

local UPLOAD, SETTLE = 40, 60
local COMMIT = string.rep("a", 40)
local HAND = "hand"

type Version = { number: number, bytes: string }
type Landing = { at: number, placeId: string, bytes: string, answer: (number: number) -> () }
type World = {
	files: { [string]: string },
	places: { [string]: { Version } },
	landings: { Landing },
	now: number,
	busy: boolean,
	pause: () -> (),
	landed: (placeId: string, bytes: string) -> (),
	send: (placeId: string, bytes: string, delay: number, answer: (number: number) -> ()) -> (),
	settle: (seconds: number) -> (),
	fault: (placeId: string) -> string?,
	store: Journal.Store,
	host: Transaction.Host,
}

local function digest(bytes: string): string
	return "sum-" .. bytes
end

local function world(): World
	local at: World
	local store: Journal.Store = {
		read = function(path)
			return at.files[path]
		end,
		write = function(path, bytes)
			at.pause()
			at.files[path] = bytes
			at.pause()
		end,
	}
	local server: Publication.Host = {
		readPlace = function(_: string, universeId: string, placeId: string): unknown
			at.pause()
			if at.fault(placeId) == "blind" and #at.places[placeId] > 1 then
				return nil
			end
			return { path = "universes/" .. universeId .. "/places/" .. placeId, root = placeId:sub(-1) == "1" }
		end,
		publish = function(_: string, _: string, placeId: string, bytes: string): (string, unknown, unknown)
			local fault = at.fault(placeId)
			if fault == "refuse" then
				error("refused", 0)
			end
			local number: number? = nil
			if fault ~= "lost" then
				at.send(placeId, bytes, 0, function(landed)
					number = landed
				end)
			end
			at.pause()
			if fault == "timeout" or number == nil then
				error("timeout", 0)
			end
			return tostring(number), {}, { status = 200, versionNumber = number }
		end,
		preflightRefusal = function(problem)
			return if problem == "refused" then "destination_preflight_failed" else nil
		end,
		validDestination = function()
			return true
		end,
		describeFailure = tostring,
	}
	local created: World = {
		files = {},
		places = {},
		landings = {},
		now = 1000,
		busy = false,
		pause = function() end,
		fault = function(): string?
			return nil
		end,
		landed = function() end,
		send = function(placeId, bytes, delay, answer)
			table.insert(at.landings, { at = at.now + delay, placeId = placeId, bytes = bytes, answer = answer })
			at.settle(0)
		end,
		settle = function(seconds)
			local target = at.now + seconds
			while true do
				local first: number? = nil
				for index, landing in at.landings do
					if landing.at <= target and (first == nil or landing.at < at.landings[first].at) then
						first = index
					end
				end
				if first == nil then
					break
				end
				local landing = assert(table.remove(at.landings, first))
				local versions = at.places[landing.placeId]
				local number = versions[#versions].number + 1
				table.insert(versions, { number = number, bytes = landing.bytes })
				landing.answer(number)
				at.landed(landing.placeId, landing.bytes)
			end
			at.now = target
		end,
		store = store,
		host = {
			key = function(): string?
				return "key"
			end,
			now = function()
				return at.now
			end,
			lock = function(work)
				return work()
			end,
			liveVersion = function(_: string, placeId: string): number?
				at.pause()
				local versions = at.places[placeId]
				return versions[#versions].number
			end,
			place = server,
		},
	}
	at = created
	for _, placeId in { "11", "12", "13", "21", "22" } do
		at.places[placeId] = { { number = 6, bytes = "old" } }
	end
	return created
end

local function plan(id: string, bytes: string, candidate: Candidate.Candidate?): Transaction.Plan
	return {
		id = id,
		commit = COMMIT,
		candidate = candidate,
		places = {
			{ name = "lobby", universeId = "9", placeId = "11", root = true, artifact = bytes .. "-lobby" },
			{ name = "arena", universeId = "9", placeId = "12", root = false, artifact = bytes .. "-arena" },
			{ name = "shop", universeId = "9", placeId = "13", root = false, artifact = bytes .. "-shop" },
		},
	}
end

local function open(at: World, name: string?)
	return Transaction.new(
		{ name = name or "release", directory = "journal", uploadSeconds = UPLOAD, settleSeconds = SETTLE },
		at.store,
		digest
	)
end

local function release(at: World, id: string): Transaction.Outcome
	local transaction = open(at)
	local problem = transaction.prepare(plan(id, id))
	return if problem then { ok = false, reason = problem, versions = {} } else transaction.run(id, at.host)
end

local function live(at: World, placeId: string): Version
	local versions = at.places[placeId]
	return versions[#versions]
end

type Actor = {
	contract: string,
	id: string,
	plan: Transaction.Plan,
	host: Transaction.Host,
	read: { [string]: number },
	thread: thread?,
	starts: number,
	holds: boolean,
}
type Tally = { [string]: number }

local function simulate(seed: number, tally: Tally)
	local at = world()
	local state = seed * 7919 + 1
	local calm = false
	local function roll(limit: number): number
		state = state * 16807 % 2147483647
		return state % limit + 1
	end
	local function count(event: string)
		tally[event] = (tally[event] or 0) + 1
	end
	local function check(condition: boolean, problem: string)
		assert(condition, ("seed %d: %s"):format(seed, problem))
	end

	local actors: { Actor } = {}
	local names: { string } = { "lobby", "arena" }
	local order: { [string]: number } = {}
	local newest: { [string]: number } = {}
	local released = 0
	for index = 1, 2 + roll(2) - 1 do
		local staging = roll(3) == 1
		local contract, prefix = if staging then "staging" else "production", if staging then "1" else "2"
		local id = "r" .. index
		if index > 1 and actors[1].contract ~= contract then
			id = "r1"
		end
		local actor: Actor = {
			contract = contract,
			id = id,
			read = {},
			starts = 0,
			holds = false,
			host = table.clone(at.host),
			plan = { id = id, commit = COMMIT, places = {} },
		}
		for number, name in names do
			table.insert(actor.plan.places, {
				name = name,
				universeId = prefix,
				placeId = prefix .. number,
				root = number == 1,
				artifact = ("%s/%s/%s"):format(contract, id, name),
			})
		end
		actor.host.lock = function(work)
			while at.busy do
				count("waited for the lock")
				coroutine.yield()
			end
			at.busy, actor.holds = true, true
			local outcome = work()
			at.busy, actor.holds = false, false
			return outcome
		end
		actor.host.liveVersion = function(_: string, placeId: string): number?
			at.pause()
			actor.read[placeId] = #at.places[placeId]
			return live(at, placeId).number
		end
		table.insert(actors, actor)
	end

	at.store.write = function(path: string, bytes: string)
		at.pause()
		at.files[path] = bytes
		for _, actor in actors do
			if path == ("journal/%s.json"):format(actor.contract) and bytes == ('{"id":"%s"}'):format(actor.id) then
				released += 1
				order[actor.contract .. "/" .. actor.id] = released
			end
		end
		at.pause()
	end
	at.pause = function()
		if coroutine.isyieldable() then
			coroutine.yield()
		end
	end
	at.landed = function(placeId: string, bytes: string)
		if bytes == HAND then
			return
		end
		local rank = 0
		for _, actor in actors do
			for _, place in actor.plan.places do
				if place.artifact == bytes and place.placeId == placeId then
					rank = order[actor.contract .. "/" .. actor.id]
				end
			end
		end
		check(rank > 0, bytes .. " landed on place " .. placeId)
		check(rank >= (newest[placeId] or 0), bytes .. " replaced a newer release")
		newest[placeId] = rank
	end
	at.host.place.publish = function(_: string, _: string, placeId: string, bytes: string): (string, unknown, unknown)
		local kind = if calm then 1 else roll(8)
		if kind == 8 then
			count("refused")
			error("refused", 0)
		end
		local number: number? = nil
		local function answer(landed: number)
			number = landed
		end
		local length = roll(UPLOAD) - 1
		local ends = at.now + length
		if kind <= 4 then
			at.send(placeId, bytes, roll(length + 1) - 1, answer)
		else
			ends = at.now + UPLOAD
			if kind == 5 then
				count("lost upload")
			else
				count("late upload")
				at.send(placeId, bytes, roll(UPLOAD + SETTLE) - 1, answer)
			end
		end
		while at.now < ends do
			coroutine.yield()
		end
		if kind > 4 or number == nil then
			error("timeout", 0)
		end
		return tostring(number), {}, { status = 200, versionNumber = number }
	end

	local function report(actor: Actor, outcome: Transaction.Outcome)
		count(outcome.reason:match("^[%w_]+") or "")
		for _, place in actor.plan.places do
			local versions = at.places[place.placeId]
			if outcome.ok then
				local read = versions[actor.read[place.placeId]]
				check(read.bytes == place.artifact, place.artifact .. " was not live when it was reported")
				check(tostring(read.number) == outcome.versions[place.name], "reported another version")
				for index = actor.read[place.placeId] + 1, #versions do
					check(versions[index].bytes == HAND, "an upload followed a published release")
				end
			end
		end
	end
	local function start(actor: Actor)
		actor.starts += 1
		actor.thread = coroutine.create(function()
			local transaction = open(at, actor.contract)
			if transaction.prepare(actor.plan) ~= nil then
				count("prepare refused")
				return
			end
			for _ = 1, 8 do
				local outcome = transaction.run(actor.id, actor.host)
				report(actor, outcome)
				if outcome.ok or outcome.reason:find("superseded") or outcome.reason:find("replaced") then
					return
				end
				coroutine.yield()
			end
		end)
	end
	local function resume(actor: Actor)
		local thread = actor.thread
		if thread then
			local ok, problem = coroutine.resume(thread)
			check(ok, tostring(problem))
			if coroutine.status(thread) == "dead" then
				actor.thread = nil
			end
		end
	end

	for _ = 1, 500 do
		local actor = actors[roll(#actors)]
		local event = roll(100)
		if event <= 12 then
			at.settle(roll(30))
		elseif event <= 13 then
			count("hand edit")
			at.send(actor.plan.places[roll(2)].placeId, HAND, 0, function() end)
		elseif event <= 15 and actor.thread then
			count("crash")
			actor.thread = nil
			if actor.holds then
				at.busy, actor.holds = false, false
			end
		elseif actor.thread then
			resume(actor)
		elseif actor.starts < 3 and roll(20) == 1 then
			start(actor)
		end
	end

	calm = true
	for _, actor in actors do
		actor.thread = nil
	end
	at.busy = false
	at.settle(UPLOAD + SETTLE)
	for _, actor in actors do
		start(actor)
		while actor.thread do
			resume(actor)
			at.settle(1)
		end
	end
	for _, actor in actors do
		local outcome: Transaction.Outcome? = nil
		local transaction = open(at, actor.contract)
		local thread = coroutine.create(function()
			outcome = transaction.run(actor.id, actor.host)
		end)
		while coroutine.status(thread) ~= "dead" do
			local ok, problem = coroutine.resume(thread)
			check(ok, tostring(problem))
		end
		local final = assert(outcome)
		local whole = true
		for _, place in actor.plan.places do
			whole = whole and live(at, place.placeId).bytes == place.artifact
		end
		check(final.ok == whole, ("%s/%s reports %s"):format(actor.contract, actor.id, final.reason))
		check(
			transaction.state(actor.id).current == not final.reason:find("superseded"),
			"the journal names another current release"
		)
	end
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("a transaction of several places", function()
		test.it("publishes every place once and proves a repeated run without another upload", function()
			local at = world()
			local transaction = open(at)
			expect(transaction.state("one").status):toBe("missing")
			expect(transaction.prepare(plan("one", "one"))):toBeNil()
			expect(transaction.state("one").status):toBe("prepared")
			local published = { ok = true, reason = "published", versions = { lobby = "7", arena = "7", shop = "7" } }
			expect(transaction.run("one", at.host)):toEqual(published)
			expect(transaction.run("one", at.host)):toEqual(published)
			expect(#at.places["13"]):toBe(2)
			expect(transaction.state("one")):toEqual({
				status = "complete",
				current = true,
				places = {
					{ name = "lobby", status = "uploaded", attempt = 1, version = "7" },
					{ name = "arena", status = "uploaded", attempt = 1, version = "7" },
					{ name = "shop", status = "uploaded", attempt = 1, version = "7" },
				},
			})
		end)

		test.it("reports what is live in every simulated release", function()
			local tally: Tally = {}
			for seed = 1, 400 do
				simulate(seed, tally)
			end
			for _, event in
				{
					"published",
					"crash",
					"hand edit",
					"lost upload",
					"late upload",
					"refused",
					"waited for the lock",
					"publish_unsettled",
					"publish_ambiguous",
					"place_replaced",
					"transaction_superseded",
				}
			do
				expect((tally[event] or 0) >= 20):toBe(true)
			end
		end)

		test.it("keeps two transactions apart that share a directory, an id and place names", function()
			local at = world()
			expect(release(at, "one").ok):toBe(true)
			local production = open(at, "production")
			local other = plan("one", "production")
			for index, place in other.places do
				place.placeId = "2" .. index
			end
			other.places[3] = nil
			expect(production.prepare(other)):toBeNil()
			expect(production.state("one").status):toBe("prepared")
			expect(production.run("one", at.host).versions):toEqual({ lobby = "7", arena = "7" })
			expect(live(at, "21").bytes):toBe("production-lobby")
			expect(live(at, "11").bytes):toBe("one-lobby")

			local taken = plan("two", "two")
			expect(production.prepare(taken)):toBe("place_owned_by_transaction:release:lobby")
			at.files["journal/release@lobby.one.result-1.json"] = at.files["journal/production@lobby.one.result-1.json"]
			local ok, problem = pcall(open(at).run, "one", at.host)
			expect(ok):toBe(false)
			expect(tostring(problem)):toContain("journal/release@lobby.one.result-1.json")
		end)

		test.it("says that a place was replaced instead of published", function()
			local at = world()
			expect(release(at, "one").ok):toBe(true)
			at.send("12", HAND, 0, function() end)
			local outcome = release(at, "one")
			expect(outcome.reason):toBe("place_replaced:8")
			expect(outcome.place):toBe("arena")
			expect(open(at).state("one").status):toBe("complete")
			at.settle(SETTLE)
			expect(release(at, "one-again").versions):toEqual({ lobby = "8", arena = "9", shop = "8" })
		end)

		test.it("never says published when the live version cannot be read or is still old", function()
			local at = world()
			local answer: number? = nil
			at.host.liveVersion = function()
				return answer
			end
			expect(release(at, "one").reason):toBe("live_version_unreadable")
			expect(#at.places["11"]):toBe(1)
			answer = 6
			local behind = release(at, "one")
			expect(behind.reason):toBe("live_version_behind:6")
			expect(behind.versions):toEqual({ lobby = "7", arena = "7", shop = "7" })
			expect(open(at).state("one").status):toBe("uploaded")
			answer = 7
			expect(release(at, "one").ok):toBe(true)
			expect(#at.places["11"]):toBe(2)
		end)

		test.it("waits for any sent upload to settle, counted from its end or from its time limit", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "12" then "lost" else nil
			end
			local first = release(at, "one")
			expect(first.reason):toBe("publish_ambiguous")
			expect(first.place):toBe("arena")
			expect(first.versions):toEqual({ lobby = "7" })
			expect(open(at).state("one").status):toBe("uncertain")
			at.fault = function()
				return nil
			end
			at.settle(SETTLE - 10)
			expect(release(at, "one").reason):toBe("publish_unsettled:10s")
			local newer = release(at, "two")
			expect(newer.reason):toBe("publish_unsettled:10s")
			expect(newer.place):toBe("lobby")
			at.settle(10)
			expect(release(at, "two").ok):toBe(true)
			expect(open(at).run("one", at.host).reason):toBe("transaction_superseded:two")
			expect(release(at, "one").reason):toBe("transaction_superseded:two")

			at.settle(SETTLE)
			expect(open(at).prepare(plan("three", "three"))):toBeNil()
			local crashed = coroutine.create(function()
				at.pause = coroutine.yield
				open(at).run("three", at.host)
			end)
			repeat
				assert(coroutine.resume(crashed))
			until #at.places["11"] > 3
			at.pause = function() end
			expect(open(at).state("three").places[1].status):toBe("uncertain")
			expect(open(at).run("three", at.host).reason):toBe(("publish_unsettled:%ds"):format(UPLOAD + SETTLE))
		end)

		test.it("retries a refused upload at once and checks every place before the first upload", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "11" then "refuse" else nil
			end
			expect(release(at, "one").reason):toBe("destination_preflight_failed")
			expect(open(at).state("one").status):toBe("prepared")
			at.fault = function()
				return nil
			end
			at.files["journal/release@shop.one.rbxl"] = "damaged"
			local damaged = open(at).run("one", at.host)
			expect(damaged.reason):toBe("transaction_payload_changed")
			expect(damaged.place):toBe("shop")
			at.host.key = function(place)
				return if place == "arena" then nil else "key"
			end
			expect(release(at, "one").reason):toBe("credential_missing")
			expect(#at.places["11"]):toBe(1)
			at.host.key = function()
				return "key"
			end
			at.fault = function(placeId)
				return if placeId == "13" then "blind" else nil
			end
			expect(release(at, "one").ok):toBe(true)
		end)

		test.it("stops before the next upload when a newer transaction was prepared", function()
			local at = world()
			at.fault = function(placeId)
				if placeId == "12" then
					at.fault = function()
						return nil
					end
					assert(open(at).prepare(plan("two", "two")) == nil)
				end
				return nil
			end
			expect(release(at, "one").reason):toBe("transaction_superseded:two")
			expect(live(at, "12").bytes):toBe("one-arena")
			expect(live(at, "13").bytes):toBe("old")
			at.settle(SETTLE)
			expect(open(at).run("two", at.host).ok):toBe(true)
			expect(live(at, "11").bytes):toBe("two-lobby")
		end)

		test.it("refuses changed bytes, invalid plans and damaged records", function()
			local at = world()
			local transaction = open(at)
			expect(transaction.run("one", at.host).reason):toBe("transaction_missing")
			expect(transaction.prepare(plan("one", "one"))):toBeNil()
			expect(transaction.prepare(plan("one", "other"))):toBe("transaction_binding_conflict")
			expect(at.files["journal/release@lobby.one.rbxl"]):toBe("one-lobby")
			expect(transaction.prepare(plan("a/b", "one"))):toBe("transaction_id_invalid")
			expect(transaction.prepare({ id = "x", commit = COMMIT, places = {} })):toBe("transaction_empty")
			local twice = plan("x", "x")
			twice.places[2].placeId = "11"
			expect(transaction.prepare(twice)):toBe("transaction_place_duplicate:arena")
			twice.places[2].placeId = "../12"
			expect(transaction.prepare(twice)):toBe("transaction_place_id_invalid:arena")
			twice.places[2].name = "lobby"
			expect(transaction.prepare(twice)):toBe("transaction_place_name_invalid:lobby")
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
			expect(#at.places["11"]):toBe(1)

			head, reads = COMMIT, 0
			at.fault = function(placeId)
				if placeId == "13" then
					head = "moved"
				end
				return nil
			end
			expect(transaction.run("one", at.host).reason):toBe("candidate_commit_changed:moved")
			expect(reads):toBe(2)
			expect(transaction.state("one").status):toBe("uploaded")
			head = COMMIT
			expect(transaction.run("one", at.host).ok):toBe(true)
			expect(transaction.run("one", at.host).ok):toBe(true)
			expect(reads):toBe(3)
			expect(#at.places["13"]):toBe(2)
		end)
	end)
end
