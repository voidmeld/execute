--!strict
local fs = require("@std/fs")
local json = require("@std/json")
local process = require("@std/process")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Queue = require("./lib/land-queue")
local Conflicts = require("./lib/land-conflicts")
local Peers = require("./lib/lane-peers")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("reviewed landings", function()
		test.it("drains a snapshot in sequence with a single release, then holds interrupted work", function()
			Temporary.run(Temporary.root(), "landing", function(dir)
				Queue.enqueue(dir, "first", "first change")
				Queue.enqueue(dir, "broken")
				Queue.enqueue(dir, "last", "last change")
				local calls: { string } = {}
				Queue.drain(dir, dir, function(_, lane, reason)
					table.insert(calls, lane .. "/" .. (reason or ""))
					if lane == "first" then
						Queue.enqueue(dir, "later")
					end
					assert(lane ~= "broken", "failed check")
					return "abc"
				end, function() end)
				test.expect(calls):toEqual({ "first/", "broken/", "last/first change\nlast change" })
				test.expect(Queue.failed(dir).broken):toBeTruthy()
				local interrupted = Queue.enqueue(dir, "uncertain", "publish")
				fs.move(dir .. "/" .. interrupted, dir .. "/" .. interrupted:gsub("%.txt$", ".running"))
				Queue.drain(dir, dir, function(_, lane, reason)
					test.expect(lane):toBe("later")
					test.expect(reason):toBe(nil)
					return "def"
				end, function() end)
				test.expect(Queue.failed(dir).uncertain):toBeTruthy()
				return true
			end)
		end)
		test.it("keeps one detached landing active and preserves the release boundary across ticks", function()
			Temporary.run(Temporary.root(), "detached-landing", function(dir)
				local first = Queue.enqueue(dir, "first", "approved")
				local second = Queue.enqueue(dir, "second")
				local calls: { string } = {}
				local owner: string? = "original"
				local function tick()
					Queue.drain(dir, dir, function(_, lane, reason)
						table.insert(calls, lane .. "/" .. (reason or ""))
						owner = lane
						return 77
					end, function() end, function()
						return owner
					end)
				end
				tick()
				Queue.enqueue(dir, "next", "next release")
				local path = dir .. "/" .. first:gsub("%.txt$", ".log")
				fs.writeStringToFile(path, "LANDED first abcdef\n")
				tick()
				test.expect(calls):toEqual({ "first/" })
				test.expect(Queue.held(dir).second):toBeTruthy()
				owner = "recycled"
				tick()
				test.expect(calls):toEqual({ "first/", "second/approved" })
				fs.writeStringToFile(dir .. "/" .. second:gsub("%.txt$", ".log"), "FAIL second: check failed\n")
				owner = nil
				tick()
				test.expect(Queue.failed(dir).second):toBeTruthy()
				tick()
				test.expect(calls):toEqual({ "first/", "second/approved", "next/next release" })
				return true
			end)
		end)
		test.it("drops only ignored evidence from the index and refuses mixed conflicts before writing", function()
			Temporary.run(Temporary.root(), "evidence", function(dir)
				local function run(argv: { string }): process.ProcessResult
					return process.run(argv, { cwd = dir })
				end
				local function git(...: string): string
					local res = run({ "git", ... })
					assert(res.ok, res.stderr)
					return res.stdout
				end
				git("init", "-qb", "main")
				git("config", "user.name", "Fixture")
				git("config", "user.email", "fixture@example.invalid")
				fs.createDirectory(dir .. "/notes")
				fs.writeStringToFile(dir .. "/.gitignore", "/notes/\n")
				local function commit(value: string)
					for _, path in { "notes/contact [phone].md", "notes-other" } do
						fs.writeStringToFile(dir .. "/" .. path, value)
					end
					git("add", "-f", "--", "notes/contact [phone].md", "notes-other", ".gitignore")
					git("commit", "-qm", value)
				end
				commit("base")
				git("switch", "-qc", "lane")
				commit("lane")
				git("switch", "-q", "main")
				commit("main")
				test.expect(run({ "git", "merge", "lane" }).ok):toBeFalsy()
				local original = git("ls-files", "-u")
				test.expect(pcall(function()
					return Conflicts.resolve({ evidenceDir = "notes" }, dir, run, "HEAD")
				end)):toBeFalsy()
				test.expect(git("ls-files", "-u")):toBe(original)
				git("checkout", "--ours", "--", "notes-other")
				git("add", "notes-other")
				test.expect(Conflicts.resolve({ evidenceDir = "notes" }, dir, run, "HEAD")):toBeTruthy()
				test.expect(git("ls-files", "--", "notes")):toBe("")
				test.expect(fs.exists(dir .. "/notes/contact [phone].md")):toBeFalsy()
				return true
			end)
		end)
		test.it(
			"unions conflicting backlog hunks and retains timings only for surviving and newly added paths",
			function()
				Temporary.run(Temporary.root(), "backlog", function(dir)
					local function run(argv: { string }): process.ProcessResult
						return process.run(argv, { cwd = dir })
					end
					local function git(...: string): string
						local result = run({ "git", ... })
						assert(result.ok, result.stderr)
						return result.stdout
					end
					local function write(path: string, bytes: string)
						fs.writeStringToFile(dir .. "/" .. path, bytes)
					end
					git("init", "-qb", "trunk")
					git("config", "user.name", "Fixture")
					git("config", "user.email", "fixture@example.invalid")
					write("queue.md", "shared\n")
					write("timing.json", [[{"files":{"old":1,"stay":2}}]])
					write("old", "1")
					write("stay", "1")
					git("add", ".")
					git("commit", "-qm", "base")
					git("switch", "-qc", "work")
					git("rm", "old")
					write("new", "1")
					write("queue.md", "lane\nshared\n")
					write("timing.json", [[{"files":{"new":3,"stay":9}}]])
					git("add", ".")
					git("commit", "-qm", "lane change")
					git("switch", "trunk")
					write("queue.md", "trunk\nshared\n")
					write("timing.json", [[{"unit":"seconds","files":{"old":5,"stay":4}}]])
					git("commit", "-qam", "upstream change")
					git("switch", "work")
					test.expect(run({ "git", "rebase", "trunk" }).ok):toBeFalsy()
					test.expect(Conflicts.resolve({ backlog = "queue.md", timing = "timing.json" }, dir, run, "trunk"))
						:toBeTruthy()
					test.expect(fs.readFileToString(dir .. "/queue.md")):toBe("trunk\nlane\nshared\n")
					test.expect(json.deserialize(fs.readFileToString(dir .. "/timing.json")))
						:toEqual(json.deserialize([[{"unit":"seconds","files":{"stay":4,"new":3}}]]))
					return true
				end)
			end
		)
		test.it("recognizes the physical checkout root and excludes neighboring sessions", function()
			local source = Peers.source({ helpers = { "^worker " }, resources = {} }, "/work", 3, function()
				return "3 1 S Fri Nov 27 01:02:03 2026 coordinator\n"
					.. "4 1 S Fri Nov 27 01:02:03 2026 worker local\n"
					.. "5 1 S Fri Nov 27 01:02:03 2026 worker neighbor\n"
					.. "6 1 S Fri Nov 27 01:02:03 2026 worker physical\n"
			end, function(pid)
				return if pid == 4 then "/work/a" elseif pid == 5 then "/workers/b" else "/physical/c"
			end, function()
				return nil, nil
			end, function()
				error("unexpected signal")
			end, "/physical")
			test.expect(source.helpers()):toEqual({ a = true, c = true })
			local peers = source.processes()
			test.expect(#peers):toBe(2)
			for _, peer in peers do
				test.expect(peer.pid == 4 or peer.pid == 6):toBeTruthy()
			end
		end)
		test.it("resumes acquired peers in reverse order after a failed check", function()
			local order: { number } = {}
			local ok = pcall(function()
				return Peers.withPaused({
					processes = function()
						return { { pid = 7, command = "worker" }, { pid = 8, command = "worker" } }
					end,
					pause = function(pid: number)
						table.insert(order, pid)
						return function()
							table.insert(order, -pid)
						end
					end,
				}, function(): boolean
					error("check failed")
				end)
			end)
			test.expect(ok):toBeFalsy()
			test.expect(order):toEqual({ 7, 8, -8, -7 })
		end)
	end)
end
