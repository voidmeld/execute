--!strict
local Host = require("./test-host")
local fs = require("@std/fs")
local spec = require("./spec")
local Queue = require("./lib/lane-operations")
local LandQueue = require("./lib/land-queue")
local process = require("@std/process")
local Fixtures = require("./test-fixtures")
local lanePolicy = Fixtures.lanePolicy
local realHost = Fixtures.realHost
local laneHost = Fixtures.laneWorld
local runGit = Host.git(process.run)
return spec(function(it, expect, describe, inDirectory)
	describe("configured lane operations", function()
		it("distinguishes a report, an exit and a live lane at its deadline", function()
			local lane = { startedAt = 10, reported = false, alive = true }
			expect(Queue.classify(lane, 14, 5)):toBe("running")
			expect(Queue.classify(lane, 15, 5)):toBe("over the cap")
			lane.alive = false
			expect(Queue.classify(lane, 16, 5)):toBe("exited without a report")
			lane.reported = true
			expect(Queue.classify(lane, 16, 5)):toBe("reported")
			expect(pcall(Queue.classify, lane, 16, 0)):toBe(false)
		end)
		inDirectory("delivers changes between calls before polling again", "wait", function(root)
			local waitForLane = require("./lib/lane-wait")
			fs.createDirectory(root .. "/reports")
			fs.createDirectory(root .. "/next")
			fs.createDirectory(root .. "/land-queue")
			local lines = {}
			local function emit(line: string)
				table.insert(lines, line)
			end
			local function unexpected(_: number): ()
				error("missed existing change")
			end
			fs.writeStringToFile(root .. "/reports/a.txt", "one")
			waitForLane(root, unexpected, emit)
			fs.writeStringToFile(root .. "/reports/a.txt", "two")
			fs.writeStringToFile(root .. "/next/b.txt", "follow up")
			fs.writeStringToFile(root .. "/runs.tsv", "a\tno\t60\t1\t-\t-\treported\tnative\tcontinue\n")
			waitForLane(root, unexpected, emit)
			local polls = 0
			waitForLane(root, function()
				polls += 1
				assert(polls == 1)
				fs.writeStringToFile(root .. "/land-queue/results", "LANDED b")
			end, emit)
			expect(table.concat(lines, "\n")):toBe(
				"reports/a.txt\tone\ncontinue/a\tcontinuation queued\nnext/b.txt\tfollow up\nreports/a.txt\ttwo\nland-queue/results\tLANDED b"
			)
		end)
		inDirectory("starts the configured landing after its durable owner is recorded", "landing-host", function(dir)
			local host = realHost({
				"/bin/sh",
				"-c",
				[[test "$1" = -- && test "$3" = 'ready $ (now)' && printf 'LANDED %s abc123\n' "$2" && echo done >complete]],
				"fixture",
			})
			LandQueue.enqueue(dir, "ready", "ready $ (now)")
			local message = ""
			assert(process.run({ "mkfifo", dir .. "/complete" }).ok)
			local function report(line: string)
				message = line
			end
			LandQueue.drain(dir, dir, host.land, report, host.identity)
			local completed = process.run({ "cat", dir .. "/complete" }, { timeout = 15 })
			expect(completed.stdout):toBe("done\n")
			LandQueue.drain(dir, dir, host.land, report, function()
				return nil
			end)
			expect(message):toContain("LANDED ready abc123")
			expect(LandQueue.held(dir).ready):toBeFalsy()
		end)
		inDirectory(
			"reads a lane branch's tip and its commits ahead of the trunk through the standard host",
			"lane-branch-host",
			function(repo)
				local function git(...: string): string
					return runGit(repo, ...)
				end
				git("init", "-q", "-b", "trunk")
				git("config", "user.name", "Fixture")
				git("config", "user.email", "fixture@example.invalid")
				git("commit", "-q", "--allow-empty", "-m", "base")
				git("switch", "-q", "-c", "work/lane")
				git("commit", "-q", "--allow-empty", "-m", "one")
				git("commit", "-q", "--allow-empty", "-m", "two")
				local host = realHost({ "true" })
				expect(assert(host.ahead)(repo, "work/lane", "trunk")):toBe(2)
				expect(assert(host.ahead)(repo, "work/missing", "trunk")):toBeNil()
				expect(assert(host.revision)(repo, "refs/heads/work/lane")):toBe(git("rev-parse", "HEAD"))
				expect(assert(host.revision)(repo, "refs/heads/work/missing")):toBeNil()
			end
		)
		inDirectory(
			"warns at admit when a lane's branch is based on another lane's branch instead of the trunk",
			"lane-stacked",
			function(repo)
				local function git(...: string): string
					return runGit(repo, ...)
				end
				git("init", "-q", "-b", "trunk")
				git("config", "user.name", "Fixture")
				git("config", "user.email", "fixture@example.invalid")
				git("commit", "-q", "--allow-empty", "-m", "base")
				git("switch", "-q", "-c", "work/first")
				git("commit", "-q", "--allow-empty", "-m", "first")
				git("switch", "-q", "-c", "work/second")
				git("commit", "-q", "--allow-empty", "-m", "second")
				git("branch", "work/twin")
				git("switch", "-q", "trunk")
				git("switch", "-q", "-c", "work/solo")
				git("commit", "-q", "--allow-empty", "-m", "solo")
				git("branch", "work/empty", "trunk")
				local host = realHost({ "true" })
				local stacked = assert(host.stacked)
				expect(stacked(repo, "work/second", "trunk", "work/")):toEqual({ "first" })
				expect(stacked(repo, "work/first", "trunk", "work/")):toEqual({})
				expect(stacked(repo, "work/solo", "trunk", "work/")):toEqual({})
				expect(stacked(repo, "work/empty", "trunk", "work/")):toEqual({})
				expect(stacked(repo, "work/missing", "trunk", "work/")):toEqual({})
				local printed: { string } = {}
				local deps = laneHost("h", "s", printed)
				deps.stacked = host.stacked
				local policy = lanePolicy(1)
				fs.createDirectory(repo .. "/ops/queue", { makeParents = true })
				for _, name in { "second", "solo" } do
					fs.writeStringToFile(
						repo .. "/ops/queue/" .. name .. ".txt",
						"editor: no\ncap: 10m\nmodel: heavy\nWork.\n"
					)
					Queue.run(policy, "admit", repo, repo .. "/trees", deps, repo .. "/ops/queue/" .. name .. ".txt")
				end
				expect(printed):toEqual({
					"WARN second is based on lane first, not trunk; it cannot land until they do, so restack it onto trunk first",
				})
			end
		)
		inDirectory(
			"queues a continuation once when a landing fails on a rebase conflict and the lane is clean",
			"lane-restack",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				local conflict = "FAIL %s: git rebase --onto abc def: error: could not apply 123abc... change"
				local failure = ""
				local dirty = false
				local printed: { string } = {}
				fs.createDirectory(root .. "/queue", { makeParents = true })
				fs.createDirectory(root .. "/reports", { makeParents = true })
				for _, name in { "clean", "dirty", "plain" } do
					fs.createDirectory(trees .. "/" .. name, { makeParents = true })
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: no\ncap: 10m\nmodel: light\nWork.\n"
					)
					fs.writeStringToFile(root .. "/reports/" .. name .. ".txt", "Verdict: ready\n")
				end
				local deps = laneHost("h", "s", printed)
				deps.land = function(_, entries: { LandQueue.Request })
					return failure:format(entries[1].name)
				end
				deps.run = function(argv: { string }, cwd: string)
					expect(argv[2]):toBe("status")
					return if dirty and cwd:find("/dirty", 1, true) then " M file\n" else ""
				end
				local policy = lanePolicy(0)
				policy.restack = {
					note = "Rebase onto trunk, keep both sides' intent, rerun your checks and write your report. The reviewer enqueues after review.",
				}
				local function land(name: string, text: string)
					failure = text
					LandQueue.enqueue(root .. "/land-queue", name, "publish the change")
					Queue.run(policy, "tick", repo, trees, deps)
				end
				fs.createDirectory(root .. "/land-queue", { makeParents = true })
				land("plain", "FAIL %s: check failed")
				expect(table.concat(printed, "\n")).never:toContain("RESTACK")
				expect(fs.exists(root .. "/reports/plain.txt")):toBe(true)
				dirty = true
				land("dirty", conflict)
				expect(table.concat(printed, "\n")):toContain(
					"HELD dirty: landing hit a rebase conflict and its worktree has changes"
				)
				expect(fs.exists(root .. "/reports/dirty.txt")):toBe(true)
				land("clean", conflict)
				expect(table.concat(printed, "\n")):toContain("RESTACK clean: landing hit a rebase conflict")
				expect(fs.exists(root .. "/reports/clean.txt")):toBe(false)
				expect(fs.readFileToString(root .. "/reports/clean.1.txt")):toBe("Verdict: ready\n")
				expect(fs.readFileToString(root .. "/queue/clean.txt")):toContain("Operator note: Rebase onto trunk")
				expect(fs.readFileToString(root .. "/queue/clean.txt")):toContain(
					'Keep the release reason in your report for the reviewer: "publish the change".'
				)
				table.clear(printed)
				fs.writeStringToFile(root .. "/reports/clean.txt", "Verdict: ready\n")
				land("clean", conflict)
				expect(table.concat(printed, "\n")):toContain("FAIL clean git rebase")
				expect(table.concat(printed, "\n")).never:toContain("RESTACK")
				expect(fs.exists(root .. "/reports/clean.txt")):toBe(true)
			end
		)
		it("sizes lane caps in minutes or hours within the configured bounds", function()
			local caps: Queue.Caps = { minimum = 900, maximum = 172800, open = 1209600 }
			expect(Queue.capSeconds(caps, "15m")):toBe(900)
			expect(Queue.capSeconds(caps, "48h")):toBe(172800)
			expect(Queue.capSeconds(caps, "none")):toBe(1209600)
			expect(Queue.capSeconds(caps, "10m")):toBe(nil)
			expect(Queue.capSeconds(caps, "49h")):toBe(nil)
			expect(Queue.capSeconds(caps, "2d")):toBe(nil)
			expect(Queue.capSeconds({ minimum = 900, maximum = 3600 }, "none")):toBe(nil)
			expect(Queue.capRule(caps)):toBe("use one cap: <minutes>m or <hours>h between 15m and 48h, or cap: none")
		end)
	end)
end)
