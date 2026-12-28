--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local Command = require("./lib/command-result")
local Pipeline = require("./lib/release-pipeline")
local Promotion = require("./lib/promotion")

local ONE, TWO, TREE = string.rep("1", 40), string.rep("2", 40), string.rep("f", 40)

type State = {
	files: { [string]: string },
	uploads: { string },
	log: { string },
	refuse: { [string]: string },
	verify: string?,
	banked: string?,
	preflight: string?,
	unwritable: string?,
	freezes: number,
}

local function fixture(): (State, Pipeline.Pipeline)
	local files: { [string]: string } = {}
	local uploads: { string }, log: { string } = {}, {}
	local refuse: { [string]: string } = {}
	local state: State = { files = files, uploads = uploads, log = log, refuse = refuse, freezes = 0 }
	local pipeline: Pipeline.Pipeline = {
		contract = "spec.release.v1",
		label = "release",
		channels = {
			{ name = "staging", targets = { "lobby", "arena" } },
			{ name = "production", targets = { "live" } },
		},
		paths = {
			active = function(channel)
				return channel .. ".json"
			end,
			retained = function(channel, commit)
				return channel .. "." .. commit .. ".json"
			end,
		},
		store = {
			read = function(path)
				return files[path]
			end,
			write = function(path, bytes)
				assert(path ~= state.unwritable, "disk full")
				files[path] = bytes
			end,
		},
		preflight = function()
			return {
				{
					name = "source",
					run = function(): (string?, string?)
						return state.preflight, nil
					end,
				},
			}
		end,
		freeze = function(commit): (Pipeline.Frozen?, string?, string?)
			state.freezes += 1
			return { tree = TREE, root = "/frozen/" .. commit, files = { ["src/a"] = commit } }, nil, nil
		end,
		verify = function()
			return state.verify
		end,
		publish = function(record, target): (string?, string?)
			local problem = refuse[target]
			if problem == "throw" then
				error("connection lost")
			elseif problem then
				return nil, problem
			end
			table.insert(uploads, record.channel .. "/" .. target)
			return tostring(#uploads), nil
		end,
		banked = function()
			return state.banked
		end,
		lock = function(work)
			table.insert(log, "locked")
			return work()
		end,
		log = function(line)
			table.insert(log, line)
		end,
	}
	return state, pipeline
end

local function last(outcome: Promotion.Outcome): string
	return outcome.lines[#outcome.lines]
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("release pipeline", function()
		it("freezes once and promotes the same files through each channel", function()
			local state, pipeline = fixture()
			local early = Pipeline.run(pipeline, "production", ONE, "faster join")
			expect(last(early)):toBe("release: production promote HOLD pipeline_promotion_missing staging")
			expect(Pipeline.run(pipeline, "staging", ONE, "faster join").ok):toBe(true)
			expect(Pipeline.published(pipeline, "staging", ONE)):toBe(true)
			expect(Pipeline.run(pipeline, "production", ONE, "faster join").ok):toBe(true)
			expect(state.uploads):toEqual({ "staging/lobby", "staging/arena", "production/live" })
			expect(state.freezes):toBe(1)
			local record = assert(Pipeline.decode(state.files["production.json"], "spec.release.v1", "production"))
			expect(record.files):toEqual({ ["src/a"] = ONE })
			expect(record.versions):toEqual({ live = "3" })
			local again = Pipeline.run(pipeline, "production", ONE, "faster join")
			expect(last(again)):toBe("release: production record HOLD pipeline_already_published " .. ONE)
		end)

		it("holds a partial upload and resumes only the missing targets", function()
			local state, pipeline = fixture()
			state.refuse.arena = "destination_unavailable"
			local held = Pipeline.run(pipeline, "staging", ONE, "faster join")
			expect(last(held)):toBe("release: staging upload HOLD destination_unavailable arena")
			local record = assert(Pipeline.resume(pipeline, "staging", ONE))
			expect(record.phase):toBe("held")
			expect(record.versions):toEqual({ lobby = "1" })
			state.refuse.arena = "throw"
			local threw = Pipeline.run(pipeline, "staging", ONE, "faster join")
			expect(last(threw):find("pipeline_publish_threw arena:", 1, true) ~= nil):toBe(true)
			state.refuse.arena = nil
			expect(Pipeline.run(pipeline, "staging", ONE, "faster join").ok):toBe(true)
			expect(state.uploads):toEqual({ "staging/lobby", "staging/arena" })
			expect(state.freezes):toBe(1)
		end)

		it("recovers an interrupted save and refuses divergent or repeated records", function()
			local state, pipeline = fixture()
			state.refuse.lobby = "offline"
			Pipeline.run(pipeline, "staging", ONE, "faster join")
			local frozen = state.files["staging.json"]
			state.refuse.lobby = nil
			state.refuse.arena = "offline"
			Pipeline.run(pipeline, "staging", ONE, "faster join")
			local uploaded = state.files["staging.json"]
			state.files["staging.json"] = frozen
			expect(assert(Pipeline.resume(pipeline, "staging", ONE)).versions):toEqual({ lobby = "1" })
			state.files["staging.json"] = uploaded
			state.files["staging." .. ONE .. ".json"] = frozen
			local _, mismatch = Pipeline.resume(pipeline, "staging", ONE)
			expect(mismatch):toBe("pipeline_record_mismatch")
			state.files["staging." .. ONE .. ".json"] = uploaded
			state.refuse.arena = nil
			expect(Pipeline.run(pipeline, "staging", TWO, "faster join").ok):toBe(true)
			local _, repeated = Pipeline.resume(pipeline, "staging", ONE)
			expect(repeated):toBe("pipeline_commit_repeated")
			state.files["staging.json"] = "{}"
			local _, invalid = Pipeline.resume(pipeline, "staging", TWO)
			expect(invalid):toBe("pipeline_record_invalid")
		end)

		it("uploads nothing after a refused preflight, changed candidate or unsaved record", function()
			local state, pipeline = fixture()
			state.preflight = "dirty_tree"
			local dirty = Pipeline.run(pipeline, "staging", ONE, "faster join")
			expect(last(dirty)):toBe("release: staging source HOLD dirty_tree")
			expect(next(state.files)):toBe(nil)
			state.preflight, state.verify = nil, "candidate_checkout_dirty"
			expect(Pipeline.run(pipeline, "staging", ONE, "faster join").ok):toBe(false)
			state.verify, state.unwritable = nil, "staging.json"
			local unsaved = Pipeline.run(pipeline, "staging", ONE, "faster join")
			expect(last(unsaved)):toBe("release: staging record HOLD pipeline_record_unsaved receipt_write_failed")
			expect(state.uploads):toEqual({})
			state.unwritable = nil
			expect(Pipeline.run(pipeline, "staging", ONE, " ").ok):toBe(false)
			expect(Pipeline.run(pipeline, "unknown", ONE, "faster join").ok):toBe(false)
			expect(Pipeline.run(pipeline, "staging", "main", "faster join").ok):toBe(false)
		end)

		it("does not call an unbanked upload published and never fails on retention", function()
			local state, pipeline = fixture()
			state.banked = "receipt_missing"
			local unbanked = Pipeline.run(pipeline, "staging", ONE, "faster join")
			expect(last(unbanked)):toBe("release: staging bank HOLD receipt_missing")
			expect(Pipeline.published(pipeline, "staging", ONE)):toBe(false)
			state.banked = nil
			pipeline.retain = function(): string
				error("retention offline")
			end
			expect(Pipeline.run(pipeline, "staging", TWO, "faster join").ok):toBe(true)
			expect(state.log[#state.log]:find("retention INCOMPLETE", 1, true) ~= nil):toBe(true)
		end)

		it("finishes an uploaded release once its receipts are banked", function()
			local state, pipeline = fixture()
			state.banked = "receipt_missing"
			Pipeline.run(pipeline, "staging", ONE, "faster join")
			state.banked = nil
			expect(Pipeline.run(pipeline, "staging", ONE, "faster join").ok):toBe(true)
			expect(#state.uploads):toBe(2)
		end)

		it("finishes a release interrupted between its two final writes", function()
			local state, pipeline = fixture()
			state.banked = "receipt_missing"
			Pipeline.run(pipeline, "staging", ONE, "faster join")
			local held = state.files["staging.json"]
			state.banked = nil
			Pipeline.run(pipeline, "staging", ONE, "faster join")
			state.files["staging.json"] = held
			expect(Pipeline.published(pipeline, "staging", ONE)):toBe(false)
			expect(Pipeline.run(pipeline, "staging", ONE, "faster join").ok):toBe(true)
			expect(Pipeline.published(pipeline, "staging", ONE)):toBe(true)
			expect(#state.uploads):toBe(2)
		end)

		it("previews without writing, locking or uploading", function()
			local state, pipeline = fixture()
			expect(Pipeline.preview(pipeline, "staging", ONE)):toEqual({
				"release: staging preview PASS starts uploads lobby, arena",
				"release: staging preview PASS comparison_unavailable",
			})
			expect(#state.log + #state.uploads + state.freezes):toBe(0)
			expect(next(state.files)):toBe(nil)
			Pipeline.run(pipeline, "staging", ONE, "faster join")
			local after = { ["src/a"] = "changed", ["src/b"] = "new" }
			expect(Pipeline.preview(pipeline, "staging", TWO, after)):toEqual({
				"release: staging preview PASS starts uploads lobby, arena",
				"release: staging preview PASS 2 files differ from " .. ONE,
				"  changed src/a",
				"  added src/b",
			})
			expect(Pipeline.diff(after, {})):toEqual({
				{ path = "src/a", kind = "removed" },
				{ path = "src/b", kind = "removed" },
			})
		end)
	end)

	describe("extended release check", function()
		it("stops the next stage on a known failure and always settles the check", function()
			local failure: string? = nil
			local events: { string } = {}
			local function sequence(): Promotion.Outcome
				return Pipeline.sequence({
					channels = { "staging", "production" },
					source = ONE,
					commit = function()
						return true
					end,
					primary = function()
						return true
					end,
					dirty = function()
						return false
					end,
					head = function()
						return ONE
					end,
					remote = function()
						return ONE, nil
					end,
					stage = function(channel)
						table.insert(events, channel)
						assert(failure ~= "throw", "stage threw")
						failure = failure or "check.log"
						return { ok = true, lines = {} }
					end,
					published = function()
						return true
					end,
					held = function(channel, problem, detail)
						return ("%s %s %s"):format(channel, problem, detail or "")
					end,
					log = function() end,
				}, {
					last = "production",
					start = function()
						return {
							close = function()
								table.insert(events, "close")
							end,
							settle = function()
								table.insert(events, "settle")
							end,
							failure = function()
								return if failure == "throw" then nil else failure
							end,
						}
					end,
				})
			end
			local outcome = sequence()
			expect(outcome):toEqual({ ok = false, lines = { "production extended_check_failed check.log" } })
			expect(events):toEqual({ "staging", "close", "settle" })
			failure = "throw"
			table.clear(events)
			expect((pcall(sequence))):toBe(false)
			expect(events):toEqual({ "staging", "settle" })
		end)
	end)

	describe("release checkout", function()
		it("resets a detached worktree and refuses the primary checkout", function()
			Temporary.run(Temporary.root(), "release-checkout", function(root)
				local repo, frozen = root .. "/repo", root .. "/frozen"
				fs.createDirectory(repo)
				local function git(arguments: { string }): process.ProcessResult
					local command = { "git", "-c", "user.name=Spec", "-c", "user.email=spec@example.invalid" }
					table.move(arguments, 1, #arguments, #command + 1, command)
					return process.run(command, { cwd = repo })
				end
				local function ok(...: string): string
					local result = git({ ... })
					assert(Command.passed(result), result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				ok("init", "--quiet")
				fs.writeStringToFile(repo .. "/value", "one")
				ok("add", "value")
				ok("commit", "--quiet", "-m", "one")
				local commit = ok("rev-parse", "HEAD")
				expect(Pipeline.checkout(git, fs.exists, frozen, commit)):toBe(nil)
				local clean = Pipeline.fingerprint(git, frozen, tostring)
				fs.writeStringToFile(frozen .. "/value", "edited")
				fs.writeStringToFile(frozen .. "/stray", "left over")
				expect(Pipeline.fingerprint(git, frozen, tostring) == clean):toBe(false)
				expect(Pipeline.checkout(git, fs.exists, frozen, commit)):toBe(nil)
				expect(fs.readFileToString(frozen .. "/value")):toBe("one")
				expect(fs.exists(frozen .. "/stray")):toBe(false)
				fs.writeStringToFile(repo .. "/draft", "keep")
				expect(Pipeline.checkout(git, fs.exists, repo, commit)):toBe("release_checkout_primary")
				expect(fs.exists(repo .. "/draft")):toBe(true)
				fs.createDirectory(frozen .. "/inner")
				expect(Pipeline.checkout(git, fs.exists, frozen .. "/inner", commit)):toBe("release_checkout_refused")
				expect(Pipeline.checkout(git, fs.exists, root .. "/other", TWO)):toBe("release_checkout_refused")
				return true
			end)
		end)
	end)
end
