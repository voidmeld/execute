--!strict
local Double = require("../../tools/test-double")
local Candidate = require("../../tools/lib/release-candidate")
local Journal = require("../../tools/lib/release-journal")
local Publication = require("./place-publication")
local Transaction = require("./place-transaction")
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
		validDestination = Double.returns(true),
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
		fault = Double.returns(nil),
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
			key = Double.returns("key"),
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
export type Tally = { [string]: number }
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
return {
	UPLOAD = UPLOAD,
	COMMIT = COMMIT,
	HAND = HAND,
	digest = digest,
	world = world,
	plan = plan,
	open = open,
	release = release,
	live = live,
	simulate = simulate,
	SETTLE = SETTLE,
}
