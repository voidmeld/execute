--!strict
local Host = require("./test-host")
local fs = require("@std/fs")
local spec = require("./spec")
local Queue = require("./lib/lane-operations")
local LandQueue = require("./lib/land-queue")
local process = require("@std/process")
local Fixtures = require("./test-fixtures")
local Lanes = require("./test-lanes")
local runGit = Host.git(process.run)
return spec(function(it, expect, describe, inDirectory)
	describe("configured lane operations", function()
		inDirectory(
			"refuses a claim while more landings wait than the limit and relanes a lane onto a fresh brief",
			"lane-relane",
			function(repo)
				local git = runGit
				Host.trunk(git, repo)
				local lane = Lanes.open(repo, 1, false, Lanes.host({ "true" }))
				local policy, printed, root, trees = lane.policy, lane.printed, lane.root, lane.trees
				local trunk = git(repo, "rev-parse", "HEAD")
				git(repo, "worktree", "add", "-q", "-b", "work/12-job", trees .. "/12-job", "trunk")
				git(trees .. "/12-job", "commit", "-q", "--allow-empty", "-m", "first step")
				git(trees .. "/12-job", "commit", "-q", "--allow-empty", "-m", "second step")
				local first = git(repo, "rev-parse", "work/12-job~1")
				local second = git(repo, "rev-parse", "work/12-job")
				local brief = "editor: no\ncap: 10m\nverified: 1234567\nmodel: medium\n\nDo the job.\n"
				lane.put("landing/12-job.txt", brief)
				lane.put("doing/busy.txt", brief)
				lane.brief("next", { model = "medium" })
				local land = root .. "/land-queue"
				LandQueue.enqueue(land, "12-job", "publish the job")
				LandQueue.enqueue(land, "other")
				local busy = LandQueue.enqueue(land, "busy")
				fs.move(land .. "/" .. busy, land .. "/" .. busy:gsub("%.txt$", ".running"))
				lane.deps.helpers = function(): { [string]: boolean }
					return {}
				end
				policy.owners = { roots = {}, orphanAge = 1800, markers = "doing", nativeClaims = true }
				policy.maxWaitingLandings = 1
				policy.relane = { landing = "landing", hold = "hold" }
				expect(lane.refused("claim", "next")):toContain(
					"the landing queue holds 2 waiting entries, more than 1; let landing absorb them before claiming next"
				)
				expect(lane.has("queue/next.txt")):toBe(true)
				expect(lane.refused("relane", "busy")):toContain("busy is landing now")
				expect(lane.has("doing/busy.txt")):toBe(true)
				expect(lane.has("queue/busyr.txt") or lane.has("queue/busy-r.txt")):toBe(false)
				lane.run("relane", "12-job")
				expect(printed[#printed]):toBe(
					"RELANED 12-job as 12r-job: 2 commits to carry, brief " .. root .. "/queue/12r-job.txt"
				)
				local fresh = lane.read("queue/12r-job.txt")
				expect(fresh:sub(1, #("editor: no\ncap: 10m\nverified: " .. trunk .. "\nmodel: medium\n\nRelane: "))):toBe(
					"editor: no\ncap: 10m\nverified: " .. trunk .. "\nmodel: medium\n\nRelane: "
				)
				Fixtures.expectContains(
					fresh,
					"  - " .. first .. " first step\n  - " .. second .. " second step\n",
					"Rerun the original brief's checks and write your report.",
					"The reviewer enqueues after review.",
					'Keep the release reason in your report for the reviewer: "publish the job".'
				)
				expect(fresh).never:toContain("enqueue at once")
				expect(fresh):toContain(root .. "/hold/12-job.txt")
				expect(fresh).never:toContain("Do the job.")
				expect(lane.read("hold/12-job.txt")):toBe(
					brief
						.. "Relaned as 12r-job: worktree and branch deleted unmerged; carry commits "
						.. first
						.. " "
						.. second
						.. "\n"
				)
				expect(lane.has("landing/12-job.txt")):toBe(false)
				expect(fs.exists(trees .. "/12-job")):toBe(false)
				expect(assert(lane.deps.revision)(repo, "refs/heads/work/12-job")):toBeNil()
				expect(LandQueue.held(land)["12-job"]):toBeFalsy()
				expect(LandQueue.held(land).other):toBeTruthy()
				expect(LandQueue.waiting(land)):toBe(1)
				lane.run("claim", "next")
				expect(printed[#printed]):toBe("CLAIMED next")
				expect(Queue.relaneName("12r-job")):toBe("12rr-job")
				expect(Queue.relaneName("plain")):toBe("plain-r")
			end
		)
		inDirectory(
			"requeues an interrupted landing's lanes only while their worktrees are clean",
			"lane-interrupted",
			function(repo)
				local git = runGit
				Host.trunk(git, repo)
				local lane = Lanes.open(repo, 1, false, Lanes.host({ "true" }))
				local root, trees = lane.root, lane.trees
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
				local landed: { string } = {}
				lane.deps.land = function(_: string, entries: { LandQueue.Request }): string | number
					for _, entry in entries do
						table.insert(landed, entry.name)
					end
					return "LANDED clean abc123"
				end
				fs.createDirectory(root .. "/tick.lock", { makeParents = true })
				expect(lane.refused("tick")):toContain("so this tick only started queued landings")
				expect(landed):toEqual({ "clean" })
				Fixtures.expectContains(
					lane.output(),
					"REQUEUED clean: its landing process ended with the lane's worktree clean",
					"FAIL dirty interrupted landing and its worktree has changes. Review before enqueuing again.",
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
