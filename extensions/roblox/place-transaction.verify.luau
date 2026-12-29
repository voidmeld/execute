--!strict
local Double = require("../../tools/test-double")
local Candidate = require("../../tools/lib/release-candidate")
local spec = require("../../tools/spec")
local Base = require("./test-transaction")
type Tally = Base.Tally
local UPLOAD = Base.UPLOAD
local COMMIT = Base.COMMIT
local HAND = Base.HAND
local digest = Base.digest
local world = Base.world
local plan = Base.plan
local open = Base.open
local release = Base.release
local live = Base.live
local simulate = Base.simulate
local SETTLE = Base.SETTLE
return spec(function(it, expect, describe)
	describe("a transaction of several places", function()
		it("publishes every place once and proves a repeated run without another upload", function()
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
		it("reports what is live in every simulated release", function()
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
		it("keeps two transactions apart that share a directory, an id and place names", function()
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
		it("refuses to replace or to vouch for a version that someone else published", function()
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
		it("sends nothing after an upload that landed without an answer until told what it replaces", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "12" then "timeout" else nil
			end
			expect(release(at, "one").reason):toBe("publish_ambiguous")
			at.fault = Double.returns(nil)
			at.settle(SETTLE)
			local held = release(at, "one")
			expect(held.reason):toBe("place_changed:1")
			expect(held.place):toBe("arena")
			expect(#at.places["12"]):toBe(2)
			expect(release(at, "one", { arena = 1 }).versions):toEqual({ lobby = "1", arena = "2", shop = "1" })
		end)
		it("prepares nothing without permission to read versions, and names the scope", function()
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
		it("stays unconfirmed until every uploaded version was read as the live one", function()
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
		it("uploads an answered version once however late the list of versions shows it", function()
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
		it("sends nothing when the claim of the place took so long that the wait it promises is short", function()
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
		it("knows its own version after a crash between the answer and the claim of the place", function()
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
		it("waits for any sent upload to settle, counted from its end or from its time limit", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "12" then "lost" else nil
			end
			local first = release(at, "one")
			expect(first.reason):toBe("publish_ambiguous")
			expect(first.place):toBe("arena")
			expect(first.versions):toEqual({ lobby = "1" })
			expect(open(at).state("one").status):toBe("uncertain")
			at.fault = Double.returns(nil)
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
		it("retries a refused upload at once and checks every place before the first upload", function()
			local at = world()
			at.fault = function(placeId)
				return if placeId == "11" then "refuse" else nil
			end
			expect(release(at, "one").reason):toBe("destination_preflight_failed")
			expect(open(at).state("one").status):toBe("prepared")
			expect(open(at).state("one").places[1]):toEqual({ name = "lobby", status = "waiting", attempt = 1 })
			at.fault = Double.returns(nil)
			at.files["journal/release@shop.one.rbxl"] = "damaged"
			local damaged = open(at).run("one", at.host)
			expect(damaged.reason):toBe("transaction_payload_changed")
			expect(damaged.place):toBe("shop")
			at.host.key = function(place)
				return if place == "arena" then nil else "key"
			end
			expect(release(at, "one").reason):toBe("credential_missing")
			expect(#at.places["11"]):toBe(1)
			at.host.key = Double.returns("key")
			at.fault = function(placeId)
				return if placeId == "13" then "blind" else nil
			end
			expect(release(at, "one").ok):toBe(true)
		end)
		it("stops before the next upload when a newer transaction was prepared", function()
			local at = world()
			at.fault = function(placeId)
				if placeId == "12" then
					at.fault = Double.returns(nil)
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
		it("refuses changed bytes, invalid plans and damaged records", function()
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
		it("never takes over a file of another tool", function()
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
		it("accepts only artifacts of the frozen candidate, checked once in its checkout", function()
			local at = world()
			local head = "moved"
			local reader: Candidate.Reader = {
				commit = function()
					return head
				end,
				clean = Double.returns(true),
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
end)
