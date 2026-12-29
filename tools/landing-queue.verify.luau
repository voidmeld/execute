--!strict
local Double = require("./test-double")
local Landings = require("./test-landing")
local fs = require("@std/fs")
local spec = require("./spec")
local Batch = require("./lib/land-batch")
local Queue = require("./lib/land-queue")
type Detached = { owner: string?, batches: { string }, lines: { string }, tick: () -> () }
type Watch = {
	label: ((entries: { Queue.Request }) -> string)?,
	tip: Queue.Tip?,
	restack: Queue.Restack?,
	clean: Queue.Clean?,
}
local function detached(dir: string, watch: Watch): Detached
	local state: Detached = { owner = nil, batches = {}, lines = {}, tick = function() end }
	local label = watch.label or Landings.names
	state.tick = function()
		Queue.drain(
			dir,
			dir,
			function(_, entries)
				table.insert(state.batches, label(entries))
				state.owner = "running"
				return 77
			end,
			Double.collect(state.lines),
			function()
				return state.owner
			end,
			watch.tip,
			watch.restack,
			nil,
			nil,
			watch.clean
		)
	end
	return state
end
return spec(function(_, expect, describe, inDirectory)
	describe("reviewed landings", function()
		inDirectory("updates a waiting lane's release reason before it lands alone", "landing-reason", function(dir)
			local entry = Queue.enqueue(dir, "fix", "release")
			Queue.enqueue(dir, "next")
			expect(Queue.enqueue(dir, "fix", "fix: recover live entry")):toBe(entry)
			local published: { string } = {}
			Queue.drain(dir, dir, function(_, entries)
				expect(#entries):toBe(1)
				local updated, problem = pcall(Queue.enqueue, dir, "fix", "release again", nil)
				expect(updated):toBe(false)
				expect(tostring(problem)):toContain("is landing now")
				local outcome = Batch("main", entries, {
					apply = function(name, tip)
						return tip .. "+" .. name
					end,
					check = function() end,
					publish = function(_, reason)
						table.insert(published, reason or "")
						return nil
					end,
				})
				expect(outcome.landed):toEqual({ "fix" })
				return "LANDED fix abc"
			end, function() end)
			expect(published):toEqual({ "fix: recover live entry" })
			expect(Queue.waiting(dir)):toBe(1)
		end)
		inDirectory(
			"gives named fixes separate landings ahead of held and fronted work",
			"queue-named-fixes",
			function(dir)
				Queue.enqueue(dir, "held")
				Queue.hold(dir, "held")
				Queue.enqueue(dir, "front", "prefix: rename")
				Queue.front(dir, "front")
				Queue.enqueue(dir, "ordinary", "fix: ")
				Queue.enqueue(dir, "first", "Production fix: restore entry")
				Queue.enqueue(dir, "second", "FIX: restore loading")
				local batches: { string } = {}
				local land = Landings.lander(batches)
				while Queue.waiting(dir) > 0 do
					Queue.drain(dir, dir, land, function() end)
				end
				expect(batches):toEqual({ "first", "second", "held", "front ordinary" })
			end
		)
		inDirectory("uses the current release reason when claiming the batch", "queue-edit-fix", function(dir)
			Queue.enqueue(dir, "former", "fix: restored")
			Queue.enqueue(dir, "current", "release")
			local selected: { Queue.Request } = {}
			Queue.drain(
				dir,
				dir,
				function(_, entries)
					selected = entries
					return "LANDED current abc"
				end,
				function() end,
				nil,
				nil,
				nil,
				nil,
				function(name)
					Queue.enqueue(dir, name, if name == "former" then "ordinary" else "Production fix: recover")
					return 1
				end
			)
			expect(selected):toEqual({ { name = "current", reason = "Production fix: recover" } })
		end)
		inDirectory(
			"lands each queued snapshot as one batch and holds interrupted work for review",
			"landing",
			function(dir)
				Queue.enqueue(dir, "first", "first change")
				Queue.enqueue(dir, "broken")
				Queue.enqueue(dir, "last", "last change")
				local calls: { string } = {}
				local function land(_: string, entries: { Queue.Request }): string
					local lines: { string } = {}
					for _, entry in entries do
						table.insert(
							lines,
							if entry.name == "broken"
								then "FAIL broken: failed check"
								else "LANDED " .. entry.name .. " abc"
						)
					end
					table.insert(calls, Landings.reasons(entries))
					Queue.enqueue(dir, "later")
					return table.concat(lines, "\n")
				end
				Queue.drain(dir, dir, land, function() end)
				expect(calls):toEqual({ "first/first change broken/ last/last change" })
				expect(Queue.failed(dir).broken):toBeTruthy()
				expect(Queue.failed(dir).last):toBeFalsy()
				expect(Queue.held(dir).later):toBeTruthy()
				local interrupted = Queue.enqueue(dir, "uncertain", "publish")
				fs.move(dir .. "/" .. interrupted, dir .. "/" .. interrupted:gsub("%.txt$", ".running"))
				Queue.drain(dir, dir, function(_, entries)
					expect(#entries):toBe(1)
					expect(entries[1].name):toBe("later")
					return "LANDED later def"
				end, function() end)
				expect(Queue.failed(dir).uncertain):toBeTruthy()
				expect(Queue.held(dir).later):toBeFalsy()
			end
		)
		inDirectory(
			"requeues an unchanged lane once after its landing process dies and fails a second interruption",
			"restarted-landing",
			function(dir)
				Queue.enqueue(dir, "steady")
				Queue.enqueue(dir, "moved")
				Queue.enqueue(dir, "release", "publish")
				local tips: { [string]: string } = { steady = "aaa", moved = "bbb", release = "ccc" }
				local batch = detached(dir, {
					tip = function(lane)
						return tips[lane]
					end,
				})
				batch.tick()
				expect(batch.batches):toEqual({ "steady moved release" })
				batch.owner = nil
				tips.moved = "ddd"
				batch.tick()
				expect(batch.batches):toEqual({ "steady moved release", "steady" })
				expect(Queue.failed(dir).steady):toBeFalsy()
				expect(Queue.held(dir).steady):toBeTruthy()
				expect(Queue.failed(dir).moved):toBeTruthy()
				expect(Queue.failed(dir).release):toBeTruthy()
				expect(table.concat(batch.lines, "\n")):toContain("REQUEUED steady")
				batch.owner = nil
				batch.tick()
				expect(batch.batches):toEqual({ "steady moved release", "steady" })
				expect(Queue.failed(dir).steady):toBeTruthy()
				expect(batch.lines[#batch.lines]):toContain("FAIL steady interrupted landing twice")
				expect(Queue.held(dir).steady):toBeTruthy()
			end
		)
		inDirectory(
			"requeues an interrupted lane whose worktree is clean after landing moved its branch",
			"clean-interrupted-landing",
			function(dir)
				Queue.enqueue(dir, "rebased")
				Queue.enqueue(dir, "dirty")
				Queue.enqueue(dir, "rebasing")
				Queue.enqueue(dir, "release", "publish")
				local tips: { [string]: string } = { rebased = "aaa", dirty = "bbb", rebasing = "ccc", release = "ddd" }
				local problems: { [string]: string } =
					{ dirty = "its worktree has changes", rebasing = "its worktree is mid-rebase or off its branch" }
				local batch = detached(dir, {
					tip = function(lane)
						return tips[lane]
					end,
					clean = function(lane)
						return problems[lane]
					end,
				})
				batch.tick()
				expect(batch.batches):toEqual({ "rebased dirty rebasing release" })
				batch.owner = nil
				for lane, tip in tips do
					tips[lane] = tip .. "+main"
				end
				batch.tick()
				expect(batch.batches):toEqual({ "rebased dirty rebasing release", "rebased" })
				expect(Queue.failed(dir).rebased):toBeFalsy()
				expect(table.concat(batch.lines, "\n")):toContain(
					"REQUEUED rebased: its landing process ended with the lane's worktree clean"
				)
				local results = fs.readFileToString(dir .. "/results")
				expect(results):toContain(
					"\tFAIL dirty interrupted landing and its worktree has changes. Review before enqueuing again.\n"
				)
				expect(results):toContain(
					"\tFAIL rebasing interrupted landing and its worktree is mid-rebase or off its branch. Review before enqueuing again.\n"
				)
				expect(results):toContain("\tFAIL release interrupted landing. Review before enqueuing again.\n")
				batch.owner = nil
				batch.tick()
				expect(Queue.failed(dir).rebased):toBeTruthy()
				expect(batch.lines[#batch.lines]):toContain("FAIL rebased interrupted landing twice")
			end
		)
		inDirectory(
			"keeps one detached batch active while later entries wait for the next batch",
			"detached-landing",
			function(dir)
				local first = Queue.enqueue(dir, "first", "approved")
				Queue.enqueue(dir, "second")
				local batch = detached(dir, { label = Landings.reasons })
				batch.owner = "original"
				batch.tick()
				Queue.enqueue(dir, "next", "next release")
				batch.tick()
				expect(batch.batches):toEqual({ "first/approved second/" })
				expect(Queue.held(dir).second):toBeTruthy()
				fs.writeStringToFile(
					dir .. "/" .. first:gsub("%.txt$", ".log"),
					"LANDED first abcdef\nFAIL second: check failed\n"
				)
				batch.owner = "recycled"
				batch.tick()
				expect(Queue.failed(dir).first):toBeFalsy()
				expect(Queue.failed(dir).second):toBeTruthy()
				expect(batch.batches):toEqual({ "first/approved second/", "next/next release" })
			end
		)
		inDirectory(
			"releases each settled lane and restacks a conflict while its batch still runs",
			"streamed-results",
			function(dir)
				local first = Queue.enqueue(dir, "early")
				Queue.enqueue(dir, "conflict")
				Queue.enqueue(dir, "late")
				local restacked: { string } = {}
				local batch = detached(dir, { restack = Double.collect(restacked) })
				batch.tick()
				local log = dir .. "/" .. first:gsub("%.txt$", ".log")
				local pidFile = dir .. "/" .. first:gsub("%.txt$", ".pid")
				local conflict = "FAIL conflict: git rebase --onto abc: could not apply 1234... change\n"
				fs.writeStringToFile(
					log,
					"10:00:00Z check early\nLANDED early abc123\n" .. conflict .. "LANDED late de"
				)
				batch.tick()
				local results = fs.readFileToString(dir .. "/results")
				expect(results):toContain("\tLANDED early abc123\n")
				expect(results):toContain("\tFAIL conflict git rebase --onto abc: could not apply 1234... change\n")
				expect(results:find("late", 1, true)):toBe(nil)
				expect(restacked):toEqual({ "conflict" })
				expect(Queue.laneState(dir, "early").running):toBe(false)
				expect(Queue.laneState(dir, "conflict").running):toBe(false)
				expect(Queue.laneState(dir, "late").running):toBe(true)
				expect(Queue.inspect(dir, function()
					return batch.owner
				end).alive):toBe(true)
				Queue.enqueue(dir, "conflict")
				expect(Queue.laneState(dir, "conflict").waiting):toBe(true)
				batch.tick()
				expect(batch.batches):toEqual({ "early conflict late" })
				fs.writeStringToFile(
					log,
					fs.readFileToString(log) .. "f456\nLANDED early abc123\n" .. conflict .. "LANDED late def456\n"
				)
				batch.tick()
				expect(Queue.laneState(dir, "late").running):toBe(false)
				expect(batch.batches):toEqual({ "early conflict late" })
				batch.owner = nil
				batch.tick()
				results = fs.readFileToString(dir .. "/results")
				expect(select(2, results:gsub("\n", ""))):toBe(3)
				expect(results):toContain("\tLANDED late def456\n")
				expect(restacked):toEqual({ "conflict" })
				expect(Queue.held(dir).early):toBeFalsy()
				expect(Queue.held(dir).conflict):toBeTruthy()
				expect(fs.exists(pidFile)):toBe(false)
				expect(fs.exists(log)):toBe(false)
				expect(batch.batches):toEqual({ "early conflict late", "conflict" })
				expect(#batch.lines):toBe(3)
			end
		)
	end)
end)
