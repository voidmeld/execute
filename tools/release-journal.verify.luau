--!strict
local json = require("@std/json")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Journal = require("./lib/release-journal")

local CANONICAL = "journal/web.json"
local COMMIT = string.rep("a", 40)

local function store(files: { [string]: string }, failing: string?): Journal.Store
	return {
		read = function(path: string): string?
			return files[path]
		end,
		write = function(path: string, bytes: string)
			assert(path ~= failing, "disk full")
			files[path] = bytes
		end,
	}
end

local function digest(bytes: string): string
	return tostring(#bytes)
end

local function outcome(status: string, reason: string): string
	return json.serialize({ target = "web", commit = COMMIT, status = status, reason = reason })
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("release journal", function()
		it("reads source and disposition only from attempts beside the exact target", function()
			local target = "root/a.b[1].json"
			local path = Journal.attemptPath(target, COMMIT, "hold-0123")
			local source, suffix = Journal.attemptParts(target, path)
			expect(source):toBe(COMMIT)
			expect(suffix):toBe("hold-0123")
			for _, other in { CANONICAL, target, path .. ".bak", path:gsub("a%.b", "axb"), "root/a.b[1].a.b/c.json" } do
				expect((Journal.attemptParts(target, other))):toBeNil()
			end
		end)
		it("reads all roots, including copies created after listing, and creates only in the primary", function()
			local files: { [string]: string } = { ["archive/log/a"] = "approved" }
			local created = ""
			local journal = Journal.rooted({ "active", "archive" }, {
				readFile = function(path)
					return files[path]
				end,
				listDirectory = function(path)
					return if path == "archive/log" then { "a", "b" } else { "b" }
				end,
				createReceipt = function(path, bytes)
					assert(files[path] == nil)
					files[path] = bytes
				end,
				ensureDirectory = function(path)
					created = path
				end,
			})
			expect(journal.list("log")):toEqual({ "log/b", "log/a" })
			expect(journal.read("log/a")):toBe("approved")
			journal.ensureDirectory("log")
			expect(created):toBe("active/log")
			journal.create("log/a", "approved")
			expect(files["active/log/a"]):toBe("approved")
			files["archive/log/a"] = "changed"
			expect((pcall(journal.read, "log/a"))):toBe(false)
		end)
		it("names attempts, payloads and repeated observations beside the target's current record", function()
			expect(Journal.attemptPath(CANONICAL, COMMIT, "pending")):toBe("journal/web." .. COMMIT .. ".pending.json")
			expect(Journal.payloadPath(CANONICAL, COMMIT, "bin")):toBe("journal/web." .. COMMIT .. ".bin")
			expect(Journal.statusSuffix("PUBLISHED_AWAITING_CHECK")):toBe("published-awaiting-check")
			expect(Journal.observationPath(CANONICAL, COMMIT, "HOLD", "four", digest)):toBe(
				"journal/web." .. COMMIT .. ".hold-4.json"
			)
		end)

		it("records a terminal outcome immutably before pointing the target's current record at it", function()
			local files: { [string]: string } = {}
			local bytes = outcome("AMBIGUOUS", "upload_ambiguous")
			local immutable, problem =
				Journal.record(store(files), CANONICAL, COMMIT, "AMBIGUOUS", bytes, false, digest)
			expect(problem):toBeNil()
			expect(immutable):toBe(Journal.attemptPath(CANONICAL, COMMIT, "ambiguous"))
			expect(files[CANONICAL]):toBe(bytes)
			expect(files[assert(immutable)]):toBe(bytes)
			local again = outcome("AMBIGUOUS", "other")
			expect(select(2, Journal.record(store(files), CANONICAL, COMMIT, "AMBIGUOUS", again, false, digest))):toBe(
				"immutable_receipt_exists"
			)
			expect(files[CANONICAL]):toBe(bytes)
			local refused = outcome("REFUSED", "x")
			expect(
				select(2, Journal.record(store({}, CANONICAL), CANONICAL, COMMIT, "REFUSED", refused, false, digest))
			):toBe("receipt_write_failed")
		end)

		it("keeps each different repeated observation of a hold under its own digest", function()
			local files: { [string]: string } = {}
			local first, second = outcome("HOLD", "first"), outcome("HOLD", "second look")
			Journal.record(store(files), CANONICAL, COMMIT, "HOLD", first, true, digest)
			local immutable, problem = Journal.record(store(files), CANONICAL, COMMIT, "HOLD", second, true, digest)
			expect(problem):toBeNil()
			expect(immutable):toBe(Journal.observationPath(CANONICAL, COMMIT, "HOLD", second, digest))
			expect(files[Journal.attemptPath(CANONICAL, COMMIT, "hold")]):toBe(first)
			expect(files[CANONICAL]):toBe(second)
			expect(select(2, Journal.record(store(files), CANONICAL, COMMIT, "HOLD", second, true, digest))):toBeNil()
		end)

		it("accepts a rewrite of an immutable document only when it decodes to the same document", function()
			local files = { ["a.json"] = '{"b":2,"a":1}' }
			expect(Journal.writeOnceDocument(store(files), "a.json", '{"a":1,"b":2}')):toBeNil()
			expect(Journal.writeOnceDocument(store(files), "a.json", '{"a":1}')):toBe("immutable_receipt_exists")
			expect(Journal.writeOnceDocument(store(files), "new.json", '{"a":[1,2]}')):toBeNil()
			expect(Journal.sameDocument('{"a":[1,2]}', '{"a":[2,1]}')):toBe(false)
		end)

		it("resolves an ambiguous upload by whether the destination changed since the attempt", function()
			local attempted = 1780000000
			expect({ Journal.landedSince(attempted + 0.75, "2026-05-28T20:26:40Z") }):toEqual({ true, attempted })
			expect({ Journal.landedSince(attempted + 1, "2026-05-28T20:26:40.999Z") }):toEqual({ false, attempted })
			expect({ Journal.landedSince(attempted, "yesterday") }):toEqual({})
			expect(Journal.epochSeconds("2024-02-29T00:00:00Z")):toBe(1709164800)
		end)
	end)
end
