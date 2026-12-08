--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local task = require("@std/task")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Promotion = require("./lib/promotion")

local SOURCE = string.rep("a", 40)
local OTHER = string.rep("b", 40)

type Fixture = { head: string, remote: string, dirty: boolean, staged: { string }, published: { [string]: boolean } }

local function sequence(fixture: Fixture, logs: { string }): Promotion.Sequence
	return {
		channels = { "development", "staging", "production" },
		source = SOURCE,
		commit = function(value: string): boolean
			return #value == 40
		end,
		primary = function(): boolean
			return true
		end,
		dirty = function(): boolean
			return fixture.dirty
		end,
		head = function(): string
			return fixture.head
		end,
		remote = function(): (string?, string?)
			return fixture.remote, nil
		end,
		stage = function(channel: string): Promotion.Outcome
			table.insert(fixture.staged, channel)
			return { ok = channel ~= "refused", lines = { channel .. " staged" } }
		end,
		published = function(channel: string): boolean
			return fixture.published[channel] ~= false
		end,
		held = function(channel: string, problem: string, detail: string?): string
			return ("%s HOLD %s %s"):format(channel, problem, detail or "")
		end,
		log = function(line: string)
			table.insert(logs, line)
		end,
	}
end

local function fixture(): Fixture
	return { head = SOURCE, remote = SOURCE, dirty = false, staged = {}, published = {} }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("channel promotion sequence", function()
		it("promotes one source through every channel in order and proves each publication", function()
			local logs: { string } = {}
			local state = fixture()
			local outcome = Promotion.sequence(sequence(state, logs))
			expect(outcome):toEqual({
				ok = true,
				lines = { "development staged", "staging staged", "production staged" },
			})
			expect(state.staged):toEqual({ "development", "staging", "production" })
			expect(logs[1]):toBe("ship: sequence START source-check development source=" .. SOURCE)
			expect(logs[2]):toBe("ship: sequence START development source=" .. SOURCE)
		end)

		it("holds before the next channel when the checkout or the remote moves away from the source", function()
			local logs: { string } = {}
			local state = fixture()
			local spec = sequence(state, logs)
			local stage = spec.stage
			spec.stage = function(channel: string): Promotion.Outcome
				state.remote = OTHER
				return stage(channel)
			end
			local outcome = Promotion.sequence(spec)
			expect(outcome.ok):toBe(false)
			expect(state.staged):toEqual({ "development" })
			expect(outcome.lines[#outcome.lines]):toBe("staging HOLD sequence_source_changed " .. SOURCE)
		end)

		it("continues while the remote moves ahead but still contains the source", function()
			local AHEAD = string.rep("c", 40)
			local function contains(ancestor: string, descendant: string): boolean
				return ancestor == SOURCE and descendant == AHEAD
			end
			local state = fixture()
			local spec = sequence(state, {})
			spec.contains = contains
			local stage = spec.stage
			spec.stage = function(channel: string): Promotion.Outcome
				state.remote = if channel == "development" then AHEAD else OTHER
				return stage(channel)
			end
			local outcome = Promotion.sequence(spec)
			expect(state.staged):toEqual({ "development", "staging" })
			expect(outcome.lines[#outcome.lines]):toBe("production HOLD sequence_source_changed " .. SOURCE)
			local pinned = Promotion.pinnedRemote(SOURCE, function(): (string?, string?)
				return state.remote, nil
			end, contains)
			state.remote = AHEAD
			expect(pinned()):toBe(SOURCE)
			state.remote = OTHER
			expect(pinned()):toBe(OTHER)
			expect(Promotion.onRemote(SOURCE, AHEAD, nil)):toBe(false)
			expect(Promotion.onRemote(SOURCE, nil, contains)):toBe(false)
			local unread = Promotion.pinnedRemote(SOURCE, function(): (string?, string?)
				return nil, "remote unreadable"
			end, contains)
			expect(select(2, unread())):toBe("remote unreadable")
		end)

		it("stops at an unproven publication and refuses to start from a dirty checkout", function()
			local state = fixture()
			state.published.staging = false
			local outcome = Promotion.sequence(sequence(state, {}))
			expect(state.staged):toEqual({ "development", "staging" })
			expect(outcome.lines[#outcome.lines]):toBe("staging HOLD sequence_publication_unproven " .. SOURCE)
		end)

		it("holds a channel the product does not admit before staging it", function()
			local state = fixture()
			local spec = sequence(state, {})
			spec.admit = function(channel: string): string?
				return if channel == "production" then "smoke missing" else nil
			end
			local outcome = Promotion.sequence(spec)
			expect(outcome.ok):toBe(false)
			expect(state.staged):toEqual({ "development", "staging" })
			expect(outcome.lines[#outcome.lines]):toBe("production HOLD sequence_not_admitted smoke missing")
			local dirty = fixture()
			dirty.dirty = true
			local refused = Promotion.sequence(sequence(dirty, {}))
			expect(refused.lines):toEqual({ "development HOLD clean_primary_source_required " })
			expect(#dirty.staged):toBe(0)
		end)
	end)

	describe("supervised stage", function()
		it("encodes heartbeats and reports a phase that stayed silent past its budget", function()
			local beat = { pid = 42, at = 100, phase = "build START", budget = 30 }
			expect(Promotion.decodeBeat(Promotion.encodeBeat(beat))):toEqual(beat)
			expect(Promotion.decodeBeat("not a beat")):toBeNil()
			expect(Promotion.stalled(beat, 130)):toBeNil()
			expect(Promotion.stalled(beat, 131)):toBe('phase="build START" silent for 31s (limit 30s)')
		end)

		it("kills the process tree named by a stale heartbeat and returns the stall with the result", function()
			Temporary.run(Temporary.root(), "promotion-supervise", function(root)
				local killed: { number } = {}
				local beatPath = root .. "/beat.txt"
				local result, stalled = Promotion.supervise({ "stage" }, {
					stopPath = root .. "/stop",
					beatPath = beatPath,
					budget = 60,
					env = { STAGE_BEAT = beatPath },
					timeout = nil,
					terminate = false,
					run = function(command: { string }, options: process.ProcessRunOptions): Promotion.Result
						expect(command):toEqual({ "stage" })
						local env: { [string]: string } = options.env or {}
						expect(env.STAGE_BEAT):toBe(beatPath)
						fs.writeStringToFile(
							beatPath,
							Promotion.encodeBeat({ pid = 4242, at = os.time() - 100, phase = "upload", budget = 10 })
						)
						local waited = os.clock()
						while #killed == 0 and os.clock() - waited < 10 do
							task.wait(0.05)
						end
						return { exitcode = 137, stdout = "", stderr = "" }
					end,
					killTree = function(pid: number)
						table.insert(killed, pid)
					end,
					interrupted = function() end,
				})
				expect(killed):toEqual({ 4242 })
				expect(result.exitcode):toBe(137)
				expect(stalled and stalled:match('^phase="upload" silent for')):toBeTruthy()
				expect(fs.exists(beatPath)):toBe(false)
				return true
			end)
		end)

		it("retries a read that returns nothing and names the stall after the last attempt", function()
			local logs: { string } = {}
			local clock = 0
			local host: Promotion.ReadHost = {
				label = "release",
				clock = function(): number
					return clock
				end,
				wait = function()
					clock += 1
					task.wait()
				end,
				log = function(line: string)
					table.insert(logs, line)
				end,
				stallSeconds = 2,
				attempts = 2,
			}
			expect(Promotion.boundedRead(function(path: string): string?
				return path .. " bytes"
			end, "plan.json", host)):toBe("plan.json bytes")
			local released = false
			local ok, problem = pcall(Promotion.boundedRead, function(): string?
				while not released do
					task.wait(0.01)
				end
				return nil
			end, "plan.json", host)
			released = true
			expect(ok):toBe(false)
			expect(problem):toBe(
				"release_read_stalled: reading plan.json returned nothing in 2 attempts of 2s; rerun the same release command"
			)
			expect(logs):toEqual({
				"release: read RETRY attempt=1/2 path=plan.json returned nothing for 2s",
				"release: read RETRY attempt=2/2 path=plan.json returned nothing for 2s",
			})
		end)

		it("runs commands together and keeps a failed runner as a result in its place", function()
			local results = Promotion.parallel({ { "one" }, { "two" } }, function(command: { string }): Promotion.Result
				if command[1] == "two" then
					error("spawn failed", 0)
				end
				return { exitcode = 0, stdout = command[1], stderr = "" }
			end)
			expect(results[1]):toEqual({ exitcode = 0, stdout = "one", stderr = "" })
			expect(results[2]):toEqual({ exitcode = 127, stdout = "", stderr = "spawn failed" })
		end)
	end)

	describe("release checkouts and frozen sources", function()
		it("removes all but the newest stale release checkout and never the one in use", function()
			local prefix = "/repo/.release/"
			local newest, older, current = string.rep("1", 40), string.rep("2", 40), string.rep("3", 40)
			local listing = table.concat({
				"worktree /repo",
				"worktree " .. prefix .. newest,
				"worktree " .. prefix .. older,
				"worktree " .. prefix .. current,
				"worktree " .. prefix .. "not-a-commit",
			}, "\n")
			local removed: { string } = {}
			local pruned = 0
			local result = Promotion.pruneCheckouts({
				listing = function(): string
					return listing
				end,
				modified = function(path: string): number?
					return if path == prefix .. newest then 20 else 10
				end,
				remove = function(path: string): boolean
					table.insert(removed, path)
					return true
				end,
				prune = function()
					pruned += 1
				end,
			}, prefix, current)
			expect(result):toEqual({ prefix .. older })
			expect(removed):toEqual({ prefix .. older })
			expect(pruned):toBe(1)
			expect(Promotion.pruneCheckouts({
				listing = function(): string
					error("unused")
				end,
				modified = function(): number?
					return nil
				end,
				remove = function(): boolean
					return true
				end,
				prune = function() end,
			}, prefix, "HEAD")):toEqual({})
		end)

		it("splits batch object output into blobs, missing objects and other kinds", function()
			local output = "aa blob 3\nabc\nbb missing\ncc tree 2\nxy\n"
			expect(Promotion.sourceEntries(output, 3)):toEqual({
				{ kind = "blob", bytes = "abc" },
				{ kind = "missing" },
				{ kind = "other" },
			})
			expect(Promotion.sourceEntries(output, 2)):toBeNil()
			expect(Promotion.sourceEntries("aa blob 9\nabc\n", 1)):toBeNil()
		end)

		it("replaces a large-file pointer with its verified local object", function()
			local object = "payload"
			local oid = string.rep("c", 64)
			local pointer = ("version https://git-lfs.github.com/spec/v1\noid sha256:%s\nsize %d\n"):format(
				oid,
				#object
			)
			local function digest(bytes: string): string
				return if bytes == object then oid else "other"
			end
			expect(Promotion.resolveLfs("plain", function(): string?
				return nil
			end, digest)):toBe("plain")
			expect(Promotion.resolveLfs(pointer, function(id: string): string?
				return if id == oid then object else nil
			end, digest)):toBe(object)
			local ok = pcall(Promotion.resolveLfs, pointer, function(): string?
				return "tampered"
			end, digest)
			expect(ok):toBe(false)
		end)
	end)
end
