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
local runGit = Host.git(process.run)
return spec(function(it, expect, describe, inDirectory)
	describe("configured lane operations", function()
		inDirectory(
			"refuses a claim while more landings wait than the limit and relanes a lane onto a fresh brief",
			"lane-relane",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				local git = runGit
				git(repo, "init", "-q", "-b", "trunk")
				git(repo, "config", "user.name", "Fixture")
				git(repo, "config", "user.email", "fixture@example.invalid")
				git(repo, "commit", "-q", "--allow-empty", "-m", "base")
				local trunk = git(repo, "rev-parse", "HEAD")
				git(repo, "worktree", "add", "-q", "-b", "work/12-job", trees .. "/12-job", "trunk")
				git(trees .. "/12-job", "commit", "-q", "--allow-empty", "-m", "first step")
				git(trees .. "/12-job", "commit", "-q", "--allow-empty", "-m", "second step")
				local first = git(repo, "rev-parse", "work/12-job~1")
				local second = git(repo, "rev-parse", "work/12-job")
				for _, directory in { "queue", "doing", "landing" } do
					fs.createDirectory(root .. "/" .. directory, { makeParents = true })
				end
				local brief = "editor: no\ncap: 10m\nverified: 1234567\nmodel: medium\n\nDo the job.\n"
				fs.writeStringToFile(root .. "/landing/12-job.txt", brief)
				fs.writeStringToFile(root .. "/doing/busy.txt", brief)
				fs.writeStringToFile(root .. "/queue/next.txt", "editor: no\ncap: 10m\nmodel: medium\nWork.\n")
				local land = root .. "/land-queue"
				LandQueue.enqueue(land, "12-job", "publish the job")
				LandQueue.enqueue(land, "other")
				local busy = LandQueue.enqueue(land, "busy")
				fs.move(land .. "/" .. busy, land .. "/" .. busy:gsub("%.txt$", ".running"))
				local printed: { string } = {}
				local deps = realHost({ "true" })
				deps.print = function(line: string)
					table.insert(printed, line)
				end
				deps.helpers = function(): { [string]: boolean }
					return {}
				end
				local policy = lanePolicy(1)
				policy.owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true }
				policy.maxWaitingLandings = 1
				policy.relane = { landing = "landing", hold = "hold" }
				local claimed, refusal = pcall(Queue.run, policy, "claim", repo, trees, deps, "next", nil)
				expect(claimed):toBe(false)
				expect(tostring(refusal)):toContain(
					"the landing queue holds 2 waiting entries, more than 1; let landing absorb them before claiming next"
				)
				expect(fs.exists(root .. "/queue/next.txt")):toBe(true)
				local landing, problem = pcall(Queue.run, policy, "relane", repo, trees, deps, "busy", nil)
				expect(landing):toBe(false)
				expect(tostring(problem)):toContain("busy is landing now")
				expect(fs.exists(root .. "/doing/busy.txt")):toBe(true)
				expect(fs.exists(root .. "/queue/busyr.txt") or fs.exists(root .. "/queue/busy-r.txt")):toBe(false)
				Queue.run(policy, "relane", repo, trees, deps, "12-job")
				expect(printed[#printed]):toBe(
					"RELANED 12-job as 12r-job: 2 commits to carry, brief " .. root .. "/queue/12r-job.txt"
				)
				local fresh = fs.readFileToString(root .. "/queue/12r-job.txt")
				expect(fresh:sub(1, #("editor: no\ncap: 10m\nverified: " .. trunk .. "\nmodel: medium\n\nRelane: "))):toBe(
					"editor: no\ncap: 10m\nverified: " .. trunk .. "\nmodel: medium\n\nRelane: "
				)
				expect(fresh):toContain("  - " .. first .. " first step\n  - " .. second .. " second step\n")
				expect(fresh):toContain("Rerun the original brief's checks and write your report.")
				expect(fresh):toContain("The reviewer enqueues after review.")
				expect(fresh):toContain('Keep the release reason in your report for the reviewer: "publish the job".')
				expect(fresh).never:toContain("enqueue at once")
				expect(fresh):toContain(root .. "/hold/12-job.txt")
				expect(fresh).never:toContain("Do the job.")
				expect(fs.readFileToString(root .. "/hold/12-job.txt")):toBe(
					brief
						.. "Relaned as 12r-job: worktree and branch deleted unmerged; carry commits "
						.. first
						.. " "
						.. second
						.. "\n"
				)
				expect(fs.exists(root .. "/landing/12-job.txt")):toBe(false)
				expect(fs.exists(trees .. "/12-job")):toBe(false)
				expect(assert(deps.revision)(repo, "refs/heads/work/12-job")):toBeNil()
				expect(LandQueue.held(land)["12-job"]):toBeFalsy()
				expect(LandQueue.held(land).other):toBeTruthy()
				expect(LandQueue.waiting(land)):toBe(1)
				Queue.run(policy, "claim", repo, trees, deps, "next")
				expect(printed[#printed]):toBe("CLAIMED next")
				expect(Queue.relaneName("12r-job")):toBe("12rr-job")
				expect(Queue.relaneName("plain")):toBe("plain-r")
			end
		)
		inDirectory(
			"requeues an interrupted landing's lanes only while their worktrees are clean",
			"lane-interrupted",
			function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				local git = runGit
				git(repo, "init", "-q", "-b", "trunk")
				git(repo, "config", "user.name", "Fixture")
				git(repo, "config", "user.email", "fixture@example.invalid")
				git(repo, "commit", "-q", "--allow-empty", "-m", "base")
				local land = root .. "/land-queue"
				for _, name in { "clean", "dirty", "rebasing" } do
					local tree = trees .. "/" .. name
					git(repo, "worktree", "add", "-q", "-b", "work/" .. name, tree, "trunk")
					local file = if name == "rebasing" then "shared.txt" else name .. ".txt"
					fs.writeStringToFile(tree .. "/" .. file, name .. "\n")
					git(tree, "add", file)
					git(tree, "commit", "-q", "-m", name)
					local entry = LandQueue.enqueue(land, name):gsub("%.txt$", "")
					fs.writeStringToFile(land .. "/" .. entry .. ".tip", git(tree, "rev-parse", "HEAD"))
					fs.move(land .. "/" .. entry .. ".txt", land .. "/" .. entry .. ".running")
				end
				fs.writeStringToFile(repo .. "/shared.txt", "trunk\n")
				git(repo, "add", "shared.txt")
				git(repo, "commit", "-q", "-m", "trunk moved")
				git(trees .. "/clean", "rebase", "-q", "--onto", "trunk", "trunk~1")
				fs.writeStringToFile(trees .. "/dirty/stray.txt", "left behind\n")
				expect(process.run({ "git", "rebase", "-q", "trunk" }, { cwd = trees .. "/rebasing" }).ok):toBe(false)
				local printed: { string } = {}
				local landed: { string } = {}
				local deps = realHost({ "true" })
				deps.print = function(line: string)
					table.insert(printed, line)
				end
				deps.land = function(_: string, entries: { LandQueue.Request }): string | number
					for _, entry in entries do
						table.insert(landed, entry.name)
					end
					return "LANDED clean abc123"
				end
				local policy = lanePolicy(1)
				fs.createDirectory(root .. "/tick.lock", { makeParents = true })
				local ticked, busy = pcall(Queue.run, policy, "tick", repo, trees, deps, nil, nil)
				expect(ticked):toBe(false)
				expect(tostring(busy)):toContain("so this tick only started queued landings")
				expect(landed):toEqual({ "clean" })
				local log = table.concat(printed, "\n")
				expect(log):toContain("REQUEUED clean: its landing process ended with the lane's worktree clean")
				expect(log):toContain(
					"FAIL dirty interrupted landing and its worktree has changes. Review before enqueuing again."
				)
				expect(log):toContain(
					"FAIL rebasing interrupted landing and its worktree is mid-rebase or off its branch. Review before enqueuing again."
				)
				expect(LandQueue.failed(land).clean):toBe(false)
			end
		)
		it("accepts a report summary only with a verdict word and exactly one line of each other kind", function()
			local Reports = require("./lib/lane-reports")
			local good = "Verdict: ready\nCommits: a1\nChecks: spec 0\nFrames: none\nUnproven: none\nNext: land\n"
			expect(Reports.summaryProblem(good)):toBeNil()
			local wrongVerdict = string.gsub(good, "ready", "great")
			expect(Reports.summaryProblem(wrongVerdict)):toContain("ready|blocked|finding")
			local repeated = good .. "Checks: again\n"
			expect(Reports.summaryProblem(repeated)):toContain("one Checks: line")
		end)
	end)
end)
