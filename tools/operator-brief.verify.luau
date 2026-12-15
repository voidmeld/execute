--!strict
local Bdd = require("@verify/src/bdd")
local Brief = require("./lib/operator-brief")
local Reports = require("./lib/lane-reports")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local fs = require("@std/fs")

local COMMITS: { [string]: { string } } = {
	alpha = { "a2", "a1" },
	beta = { "b1", "a2", "a1" },
	gamma = { "g1", "a1" },
	same = { "s1" },
	delta = { "d1" },
	omega = { "w2", "w1" },
}

local function text(items: { Brief.Item }): string
	local lines: { string } = {}
	for _, item in items do
		table.insert(
			lines,
			(if item.broken then "! " else "") .. item.text .. (if item.move then " -> " .. item.move else "")
		)
	end
	return table.concat(lines, "\n")
end

local function fixture(dir: string)
	local config: Brief.Lanes = {
		repo = dir,
		stateDir = "state",
		trees = dir .. "/trees",
		branchPrefix = "work/",
		trunk = "origin/main",
		markers = "doing",
		quietAfter = 600,
		evidence = function(lane)
			return "evidence/" .. lane
		end,
		capSeconds = function(cap)
			return tonumber(cap)
		end,
		moves = {
			continue = "continue {lane} with {worker}",
			review = "review {lane}",
			stop = "stop {lane}",
			retry = "retry {lane}",
			restack = "restack {lane}",
			claim = "claim {lane}",
			landing = "recover {lane}",
			finish = "finish {lane}",
			discard = "discard {lane}",
		},
	}
	for _, name in { "doing", "hold", "reports", "land-queue" } do
		fs.createDirectory(dir .. "/state/" .. name, { makeParents = true })
	end
	local times: { [string]: number } = {}
	local host: Brief.Host = {
		now = function()
			return 10000
		end,
		modified = function(path)
			return times[path:match("evidence/.+$") or path:match("[^/]+/[^/]+$") or path]
		end,
		created = function()
			return 9000
		end,
		identity = function(pid)
			return if pid == 7 then "alive" else nil
		end,
		run = function(argv)
			if argv[2] == "for-each-ref" then
				return "refs/heads/work/alpha 2 1\nrefs/heads/work/beta 3 1\nrefs/heads/work/delta 1 9\n"
					.. "refs/heads/work/same 1 3\nrefs/heads/work/done 0 0\nrefs/heads/work/gamma 2 1\nrefs/heads/work/omega 2 4\n"
			elseif argv[2] == "cherry" then
				return if argv[4]:find("omega")
					then "- w1\n+ w2\n"
					elseif argv[4]:find("same") then "- s1\n"
					else "+ x\n"
			elseif argv[2] == "rev-list" then
				for lane, commits in COMMITS do
					if argv[3]:find(lane .. "$") then
						return table.concat(commits, "\n") .. "\n"
					end
				end
			elseif argv[2] == "log" then
				return "9100\n"
			end
			return ""
		end,
	}
	local function put(path: string, body: string?)
		fs.writeStringToFile(dir .. "/state/" .. path, body or "")
	end
	return { config = config, host = host, put = put, times = times }
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("operator brief", function()
		test.it("lists all reports until their current contents have been acknowledged", function()
			local files = { alpha = "first", beta = "second", empty = "" }
			local markers: { [string]: string } = {}
			local store: Reports.Store = {
				names = function()
					return { "beta", "alpha", "empty" }
				end,
				report = function(name)
					return files[name]
				end,
				marker = function(name)
					return markers[name]
				end,
				record = function(name, value)
					markers[name] = value
				end,
				digest = function(bytes)
					return bytes
				end,
			}
			expect(table.concat(Reports.unread(store), ",")):toBe("alpha,beta")
			expect(Reports.acknowledge(store, "alpha")):toBe("first")
			expect(table.concat(Reports.unread(store), ",")):toBe("beta")
			files.alpha = "revised"
			expect(table.concat(Reports.unread(store), ",")):toBe("alpha,beta")
		end)
		test.it("puts what is broken before every other fact and never hides a failed source", function()
			local brief = Brief.compose({
				{
					name = "Live",
					read = function()
						return { { text = "v2 proven" }, { text = "v1", move = "compare" } }
					end,
				},
				{
					name = "Reports",
					read = function(): { Brief.Item }
						error("offline", 0)
					end,
				},
				{
					name = "Work",
					read = function()
						return { { text = "one" }, { text = "two" }, { text = "three" } }
					end,
				},
			}, "pick the worst thing a user meets", 2)
			expect(brief):toContain("Next\n  Reports unknown: offline -> repair the reader of Reports\nBroken\n")
			expect(brief):toContain("Reports\n  see Broken\n")
			expect(brief):toContain("  two\n  and 1 more")
			expect(Brief.compose({}, "pick the worst", 2)):toBe("Next\n  pick the worst\nBroken\n  none")
		end)

		test.it("collapses repeated rows of one kind into one line naming their lanes", function()
			local items: { Brief.Item } = {}
			for _, lane in { "a", "b", "c" } do
				table.insert(items, {
					text = lane .. ": landing failed: long detail",
					broken = true,
					move = "retry " .. lane,
					kind = "landing failed",
					lane = lane,
				})
			end
			table.insert(
				items,
				{ text = "d: restack", broken = true, move = "restack d", kind = "restack", lane = "d" }
			)
			local brief = Brief.compose(
				{ {
					name = "Landings",
					read = function()
						return items
					end,
				} },
				"idle",
				5
			)
			expect(brief):toContain("  landing failed (3): a, b, c\n    -> retry a; likewise for the other 2")
			expect(brief):toContain("  d: restack\n    -> restack d")
			expect(brief):toContain(
				"Next\n  landing failed (3): a, b, c -> retry a; likewise for the other 2\nBroken\n"
			)
			expect(#brief:split("\n")):toBeLessThan(12)
		end)

		test.it("accepts a report only when its first eight lines hold the summary block", function()
			local block = "Verdict: finding\nCommits: none\nChecks: spec 0\nFrames: none\nUnproven: x\nNext: y\n"
			expect(Reports.summaryProblem(block .. "\nDetail.\n")):toBeNil()
			expect(Reports.summaryProblem(nil)):toContain("no report")
			expect(Reports.summaryProblem("Detail.\n" .. block)):toContain("Verdict: ready|blocked|finding")
			expect(Reports.summaryProblem("Verdict: great\n")):toContain("Verdict: ready|blocked|finding")
			expect(Reports.summaryProblem((block:gsub("finding", "ready or blocked")))):toContain("Verdict:")
			expect(Reports.summaryProblem(block .. "Verdict: ready\n")):toContain("Verdict:")
			expect(Reports.summaryProblem(block:gsub("Next: y\n", "") .. "\n\n\n\nNext: late\n")):toContain("one Next:")
			expect(Reports.summaryProblem(block .. "Next: again\n")):toContain("one Next:")
		end)

		test.it("finds the branch another is stacked on, a moved parent and commits that already landed", function()
			Temporary.run(Temporary.root(), "operator-branches", function(dir)
				local f = fixture(dir)
				local byLane: { [string]: Brief.Branch } = {}
				for _, branch in Brief.branches(f.config, f.host) do
					byLane[branch.lane] = branch
				end
				expect(byLane.done):toBeNil()
				expect(byLane.alpha.parent):toBeNil()
				expect(byLane.beta.parent):toBe("alpha")
				expect(byLane.beta.moved):toBe(false)
				expect(byLane.gamma.parent):toBe("alpha")
				expect(byLane.gamma.moved):toBe(true)
				expect(byLane.delta.parent):toBeNil()
				expect(byLane.omega.landed):toBe(1)
				return true
			end)
		end)

		test.it("separates working, quiet, capped, reported and unowned lanes", function()
			Temporary.run(Temporary.root(), "operator-lanes", function(dir)
				local f = fixture(dir)
				for _, lane in { "alpha", "beta", "gamma", "capped", "lost" } do
					f.put(
						"doing/" .. lane .. ".txt",
						"resource: no\ncap: " .. (if lane == "capped" then "500" else "5000")
					)
					if lane ~= "lost" then
						fs.createDirectory(f.config.trees .. "/" .. lane, { makeParents = true })
					end
				end
				f.put("doing/beta.txt", "resource: no\ncap: 5000\nHelper: w7\nDo it.")
				f.put("reports/gamma.txt")
				f.times["reports/gamma.txt"] = 9500
				f.put("hold/omega.txt")
				f.times["evidence/alpha"] = 9900
				local shown = text(Brief.lanes(f.config, f.host, Brief.branches(f.config, f.host)))
				expect(shown):toContain("alpha: 2 ahead, 1 behind, 16m in, quiet 1m")
				expect(shown):toContain(
					"! beta: 3 ahead, 1 behind, on alpha, 16m in, quiet 15m -> continue beta with w7"
				)
				expect(shown):toContain("! capped: no commits, 16m in, quiet 15m, over its cap -> stop capped")
				expect(shown):toContain("! lost: no worktree -> continue lost with its worker")
				expect(shown):toContain("gamma: 2 ahead, 1 behind, on alpha, reported -> review gamma")
				expect(shown):toContain("! delta: 1 ahead, 9 behind, no brief or report -> claim delta")
				expect(shown):toContain("beta: stacked on lane alpha, not on origin/main -> restack beta")
				expect(shown):toContain("1 of them already on origin/main -> restack omega")
				expect(shown):toContain("! same: all 1 commits are on origin/main -> discard same")
				expect(shown):toContain("omega: 2 ahead, 4 behind, held brief")
				return true
			end)
		end)

		test.it("shows pending, running, dead and failed landings of branches that still exist", function()
			Temporary.run(Temporary.root(), "operator-landings", function(dir)
				local f = fixture(dir)
				f.put("land-queue/000000000004-alpha.txt")
				f.put("land-queue/000000000003-beta.running")
				f.put("land-queue/000000000003-beta.pid", "7\nalive")
				f.put("land-queue/000000000002-gamma.running")
				f.put(
					"land-queue/results",
					"1\tFAIL omega old\n2\tLANDED omega abc\n3\tFAIL delta conflict in x\n4\tFAIL gone old\n"
				)
				local shown = text(Brief.landings(f.config, f.host, Brief.branches(f.config, f.host)))
				expect(shown):toBe(
					"gamma: landing now\nbeta: landing now\nalpha: waits to land\n"
						.. "! delta: landing failed: conflict in x -> retry delta"
				)
				f.put("land-queue/000000000003-beta.pid", "7\nprevious")
				local recycled = text(Brief.landings(f.config, f.host, {}))
				expect(recycled):toContain("gamma: its landing process is gone")
				expect(recycled):toContain("beta: its landing process is gone")
				return true
			end)
		end)
	end)
end
