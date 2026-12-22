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

type Version = { number: number, bytes: string, at: number }
type Landing = { at: number, placeId: string, bytes: string, answer: (number: number) -> () }
type World = {
	files: { [string]: string },
	places: { [string]: { Version } },
	landings: { Landing },
	now: number,
	lag: number,
	busy: boolean,
	pause: () -> (),
	listed: (placeId: string) -> number,
	landed: (placeId: string, bytes: string) -> (),
	send: (placeId: string, bytes: string, delay: number, answer: (number: number) -> ()) -> (),
	settle: (seconds: number) -> (),
	fault: (placeId: string) -> string?,
	store: Journal.Store,
	liveVersion: Transaction.LiveVersion,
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
		lag = 0,
		busy = false,
		pause = function() end,
		listed = function(placeId)
			local versions = at.places[placeId]
			local index = #versions
			while index > 1 and versions[index].at + at.lag > at.now do
				index -= 1
			end
			return index
		end,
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
				at.now = math.max(at.now, landing.at)
				table.insert(versions, { number = number, bytes = landing.bytes, at = at.now })
				landing.answer(number)
				at.landed(landing.placeId, landing.bytes)
			end
			at.now = target
		end,
		store = store,
		liveVersion = function(placeId: string): (number?, string?)
			at.pause()
			return at.places[placeId][at.listed(placeId)].number, nil
		end,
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
			place = server,
		},
	}
	at = created
	for _, placeId in { "11", "12", "13", "21", "22" } do
		at.places[placeId] = { { number = 0, bytes = "old", at = 0 } }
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

local function open(at: World, name: string?, liveVersion: Transaction.LiveVersion?)
	return Transaction.new(
		{ name = name or "release", directory = "journal", uploadSeconds = UPLOAD, settleSeconds = SETTLE },
		at.store,
		digest,
		liveVersion or function(placeId)
			return at.liveVersion(placeId)
		end
	)
end

local function release(at: World, id: string, replaces: { [string]: number }?): Transaction.Outcome
	local transaction = open(at)
	local problem = transaction.prepare(plan(id, id))
	return if problem then { ok = false, reason = problem, versions = {} } else transaction.run(id, at.host, replaces)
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
	liveVersion: Transaction.LiveVersion,
	read: { [string]: number },
	replaces: { [string]: number },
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
	at.lag = ({ 0, 20, SETTLE + 10, 2 * SETTLE, 4 * SETTLE })[roll(5)]
	local function count(event: string)
		tally[event] = (tally[event] or 0) + 1
	end
	local violation: string? = nil
	local function check(condition: boolean, problem: string)
		if not condition then
			violation = violation or ("seed %d: %s"):format(seed, problem)
		end
		assert(violation == nil, violation)
	end

	local actors: { Actor } = {}
	local publish: (actor: Actor, placeId: string, bytes: string) -> (string, unknown, unknown)
	local names: { string } = { "lobby", "arena" }
	local accepted: { [string]: boolean } = {}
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
			replaces = {},
			starts = 0,
			holds = false,
			host = table.clone(at.host),
			plan = { id = id, commit = COMMIT, places = {} },
			liveVersion = at.liveVersion,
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
		actor.liveVersion = function(placeId: string): (number?, string?)
			at.pause()
			if not calm and roll(30) == 1 then
				count("failed read")
				return nil, "offline"
			end
			local index = at.listed(placeId)
			if index < #at.places[placeId] then
				count("late list")
			end
			actor.read[placeId] = index
			return at.places[placeId][index].number, nil
		end
		actor.host.place = table.clone(at.host.place)
		actor.host.place.publish = function(_: string, _: string, placeId: string, bytes: string)
			return publish(actor, placeId, bytes)
		end
		table.insert(actors, actor)
	end

	at.store.write = function(path: string, bytes: string)
		at.pause()
		at.files[path] = bytes
		for _, actor in actors do
			if
				path == ("journal/transaction@%s.json"):format(actor.contract)
				and bytes:find(('"id":"%s"'):format(actor.id), 1, true)
			then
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
	local function answered(contract: string, placeId: string, number: number): boolean
		for _, actor in actors do
			for index, place in actor.plan.places do
				if actor.contract == contract and place.placeId == placeId then
					local known = open(at, contract).state(actor.id).places[index]
					for attempt = 1, if known then known.attempt else 0 do
						local path = "journal/%s@%s.%s.result-%d.json"
						local result = at.files[path:format(contract, place.name, actor.id, attempt)] or ""
						if result:find(('"placeVersionId":"%d"'):format(number), 1, true) then
							return true
						end
					end
				end
			end
		end
		return false
	end
	publish = function(actor: Actor, placeId: string, bytes: string): (string, unknown, unknown)
		local last = live(at, placeId)
		check(
			last.bytes ~= bytes or not answered(actor.contract, placeId, last.number),
			bytes .. " was uploaded again after its upload was answered"
		)
		local kind = if calm then 1 else roll(8)
		if kind == 8 then
			count("refused")
			error("refused", 0)
		end
		local read = at.places[placeId][actor.read[placeId]]
		check(
			read.bytes ~= HAND or accepted[placeId .. "@" .. read.number] == true,
			bytes .. " silently replaces a hand edit"
		)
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
		local mistaken = tonumber(outcome.reason:match("^place_changed:(%d+)$"))
		for _, place in actor.plan.places do
			check(
				place.name ~= outcome.place or not mistaken or not answered(actor.contract, place.placeId, mistaken),
				("version %d is its own"):format(mistaken or 0)
			)
		end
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
			local transaction = open(at, actor.contract, actor.liveVersion)
			if transaction.prepare(actor.plan) ~= nil then
				count("prepare refused")
				return
			end
			for _ = 1, if calm then 400 else 8 do
				local outcome = transaction.run(actor.id, actor.host, actor.replaces)
				report(actor, outcome)
				local changed = outcome.reason:match("^place_changed:(%d+)$")
				if changed and (calm or roll(3) > 1) then
					actor.replaces[outcome.place or ""] = tonumber(changed)
					for _, place in actor.plan.places do
						if place.name == outcome.place then
							accepted[place.placeId .. "@" .. changed] = true
						end
					end
				elseif outcome.ok or changed or outcome.reason:find("superseded") then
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
			check(ok and violation == nil, tostring(problem))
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
		for step = 1, 4000 do
			resume(actor)
			at.settle(if step % 10 == 0 then 100 else 0)
		end
		check(actor.thread == nil, ("%s/%s never ends"):format(actor.contract, actor.id))
	end
	for _, actor in actors do
		local outcome: Transaction.Outcome? = nil
		local transaction = open(at, actor.contract, actor.liveVersion)
		local thread = coroutine.create(function()
			outcome = transaction.run(actor.id, actor.host, actor.replaces)
		end)
		local steps = 0
		while coroutine.status(thread) ~= "dead" do
			steps += 1
			check(steps < 100, ("%s/%s is still uploading"):format(actor.contract, actor.id))
			local ok, problem = coroutine.resume(thread)
			check(ok and violation == nil, tostring(problem))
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
			local published = { ok = true, reason = "published", versions = { lobby = "1", arena = "1", shop = "1" } }
			expect(transaction.run("one", at.host)):toEqual(published)
			expect(transaction.run("one", at.host)):toEqual(published)
			expect(#at.places["13"]):toBe(2)
			expect(transaction.state("one")):toEqual({
				status = "complete",
				current = true,
				places = {
					{ name = "lobby", status = "uploaded", attempt = 1, version = "1" },
					{ name = "arena", status = "uploaded", attempt = 1, version = "1" },
					{ name = "shop", status = "uploaded", attempt = 1, version = "1" },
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
					"failed read",
					"late list",
					"unconfirmed",
					"publish_unsettled",
					"publish_ambiguous",
					"place_changed",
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
			expect(production.run("one", at.host).versions):toEqual({ lobby = "1", arena = "1" })
			expect(live(at, "21").bytes):toBe("production-lobby")
			expect(live(at, "11").bytes):toBe("one-lobby")

			local taken = plan("two", "two")
			expect(production.prepare(taken)):toBe("place_owned_by_transaction:release:lobby")
			at.files["journal/release@lobby.one.result-1.json"] = at.files["journal/production@lobby.one.result-1.json"]
			local ok, problem = pcall(open(at).run, "one", at.host, nil)
			expect(ok):toBe(false)
			expect(tostring(problem)):toContain("journal/release@lobby.one.result-1.json")
			at = world()
			expect(release(at, "one").ok):toBe(true)
			local record = "journal/release@lobby.one.result-1.json"
			at.files[record] = assert(at.files[record]):gsub('"placeId":"11"', '"placeId":"14"')
			expect((pcall(open(at).run, "one", at.host, nil))):toBe(false)
		end)

		test.it("refuses to replace or to vouch for a version that someone else published", function()
			local at = world()
			at.send("11", HAND, 0, function() end)
			local first = release(at, "one")
			expect(first.reason):toBe("place_changed:1")
			expect(first.place):toBe("lobby")
			expect(#at.places["12"]):toBe(1)
			expect(release(at, "one", { lobby = 2 }).reason):toBe("place_changed:1")
			expect(release(at, "one", { lobby = 1 }).versions):toEqual({ lobby = "2", arena = "1", shop = "1" })

			at.send("12", HAND, 0, function() end)
			at.settle(SETTLE)
			expect(release(at, "one").reason):toBe("place_changed:2")
			expect(open(at).state("one").status):toBe("complete")
			expect(release(at, "two").place):toBe("arena")
			expect(live(at, "11").bytes):toBe("one-lobby")
			expect(release(at, "two", { arena = 2 }).versions):toEqual({ lobby = "3", arena = "3", shop = "2" })
			expect(open(at).run("one", at.host).reason):toBe("transaction_superseded:two")

			at.send("13", HAND, 0, function() end)
			at.settle(SETTLE)
			expect(open(at).run("two", at.host, { shop = 3 }).versions):toEqual({ lobby = "3", arena = "3", shop = "4" })
			expect(#at.places["11"]):toBe(4)
		end)

		test.it("sends nothing after an upload that landed without an answer until told what it replaces", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "12" then "timeout" else nil
			end
			expect(release(at, "one").reason):toBe("publish_ambiguous")
			at.fault = function()
				return nil
			end
			at.settle(SETTLE)
			local held = release(at, "one")
			expect(held.reason):toBe("place_changed:1")
			expect(held.place):toBe("arena")
			expect(#at.places["12"]):toBe(2)
			expect(release(at, "one", { arena = 1 }).versions):toEqual({ lobby = "1", arena = "2", shop = "1" })
		end)

		test.it("prepares nothing without permission to read versions, and names the scope", function()
			local at = world()
			local answer: number? = nil
			at.liveVersion = function(placeId)
				return if placeId == "13" then nil else 0, "unauthorized:asset:read"
			end
			expect(release(at, "one").reason):toBe("live_version_unreadable:unauthorized:asset:read:shop")
			at.liveVersion = function()
				return answer, nil
			end
			expect(release(at, "one").reason):toBe("live_version_unreadable:no_version:lobby")
			at.liveVersion = function(): (number?, string?)
				error("offline")
			end
			expect(release(at, "one").reason):toBe("live_version_unreadable:read_failed:lobby")
			expect(next(at.files)):toBeNil()
		end)

		test.it("stays unconfirmed until every uploaded version was read as the live one", function()
			local at = world()
			local answer: number? = 0
			at.liveVersion = function()
				return answer, if answer then nil else "http_500"
			end
			expect(open(at).prepare(plan("one", "one"))):toBeNil()
			answer = nil
			expect(open(at).run("one", at.host).reason):toBe("live_version_unreadable:http_500")
			expect(#at.places["11"]):toBe(1)
			answer = 0
			local behind = release(at, "one")
			expect(behind.reason):toBe("unconfirmed:live_version_behind:0")
			expect(behind.versions):toEqual({ lobby = "1", arena = "1", shop = "1" })
			expect(open(at).state("one").status):toBe("uploaded")
			answer = nil
			expect(release(at, "one").reason):toBe("unconfirmed:live_version_unreadable:http_500")
			answer = 1
			expect(release(at, "one").ok):toBe(true)
			expect(#at.places["11"]):toBe(2)
		end)

		test.it("uploads an answered version once however late the list of versions shows it", function()
			local at = world()
			at.send("11", HAND, 0, function() end)
			at.settle(3 * SETTLE)
			at.lag = 3 * SETTLE
			local allowed = { lobby = 1 }
			for _ = 1, 3 do
				local outcome = release(at, "one", allowed)
				expect(outcome.reason):toBe(
					if outcome.place == "lobby"
						then "unconfirmed:live_version_behind:1"
						else "unconfirmed:live_version_behind:0"
				)
				at.settle(SETTLE - 1)
			end
			expect(#at.places["11"]):toBe(3)
			at.settle(3)
			expect(release(at, "one", allowed).versions):toEqual({ lobby = "2", arena = "1", shop = "1" })
			expect(#at.places["11"]):toBe(3)
		end)

		test.it("sends nothing when the claim of the place took so long that the wait it promises is short", function()
			local at = world()
			local write = at.store.write
			local slow = 2
			at.store.write = function(path, bytes)
				write(path, bytes)
				if path == "journal/place@12.json" then
					at.settle(slow)
				end
			end
			local held = release(at, "one")
			expect(held.reason):toBe("publish_claim_slow")
			expect(held.place):toBe("arena")
			expect(live(at, "12").bytes):toBe("old")
			expect(open(at).state("one").places[2].status):toBe("waiting")
			slow = 1
			expect(release(at, "one").versions):toEqual({ lobby = "1", arena = "1", shop = "1" })
		end)

		test.it("knows its own version after a crash between the answer and the claim of the place", function()
			for _, repeated in { false, true } do
				local at = world()
				expect(open(at).prepare(plan("one", "one"))):toBeNil()
				local crashed = coroutine.create(function()
					at.pause = coroutine.yield
					open(at).run("one", at.host)
				end)
				repeat
					assert(coroutine.resume(crashed))
				until at.files["journal/release@lobby.one.result-1.json"]
				at.pause = function() end
				expect(at.files["journal/place@11.json"]):toContain('"version":0')
				at.settle(UPLOAD + SETTLE)
				if repeated then
					expect(release(at, "one").ok):toBe(true)
					at.settle(SETTLE)
				end
				expect(release(at, "two").reason):toBe("published")
				expect(live(at, "11").number):toBe(2)
			end
		end)

		test.it("waits for any sent upload to settle, counted from its end or from its time limit", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "12" then "lost" else nil
			end
			local first = release(at, "one")
			expect(first.reason):toBe("publish_ambiguous")
			expect(first.place):toBe("arena")
			expect(first.versions):toEqual({ lobby = "1" })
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
			expect(open(at).run("three", at.host, { lobby = 3 }).reason):toBe(
				("publish_unsettled:%ds"):format(UPLOAD + SETTLE)
			)
		end)

		test.it("retries a refused upload at once and checks every place before the first upload", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "11" then "refuse" else nil
			end
			expect(release(at, "one").reason):toBe("destination_preflight_failed")
			expect(open(at).state("one").status):toBe("prepared")
			expect(open(at).state("one").places[1]):toEqual({ name = "lobby", status = "waiting", attempt = 1 })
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
			at.files["journal/transaction@release.one.plan.json"] =
				assert(at.files["journal/transaction@release.one.plan.json"]):gsub('"count":3', '"count":4')
			local ok, problem = pcall(transaction.state, "one")
			expect(ok):toBe(false)
			expect(tostring(problem)):toContain("journal/transaction@release.one.plan.json")
		end)

		test.it("never takes over a file of another tool", function()
			for _, path in { "journal/transaction@release.json", "journal/place@12.json" } do
				local at = world()
				at.files[path] = '{"id":"theirs"}'
				local ok, problem = pcall(open(at).prepare, plan("one", "one"), nil)
				expect(ok):toBe(false)
				expect(tostring(problem)):toContain("not a transaction record: " .. path)
				expect(at.files[path]):toBe('{"id":"theirs"}')
				expect(at.files["journal/release@lobby.one.rbxl"]):toBeNil()
			end
		end)

		test.it("accepts only artifacts of the frozen candidate, checked once in its checkout", function()
			local at = world()
			local head = "moved"
			local reader: Candidate.Reader = {
				commit = function()
					return head
				end,
				clean = function()
					return true
				end,
				digest = function(path)
					return digest(path)
				end,
			}
			local candidate: Candidate.Candidate = { commit = COMMIT, files = {} }
			local transaction = open(at)
			local release = plan("one", "one", candidate)
			expect(transaction.prepare(release, reader)):toBe("transaction_artifact_not_in_candidate:lobby")
			for _, place in release.places do
				candidate.files[place.artifact] = digest(place.artifact)
			end
			expect(transaction.prepare(release, reader)):toBe("candidate_commit_changed:moved")
			release.commit = "other"
			expect(transaction.prepare(release, reader)):toBe("transaction_candidate_commit_differs:" .. COMMIT)
			expect(next(at.files)):toBeNil()
			release.commit, head = COMMIT, COMMIT
			expect(transaction.prepare(release, reader)):toBeNil()
			head = "moved"
			expect(transaction.prepare(release, reader)):toBeNil()
			expect(transaction.run("one", at.host).ok):toBe(true)
		end)
	end)
end
