--!strict
local fs = require("@std/fs")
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
					for _, path in { "notes/proof", "notes-other" } do
						fs.writeStringToFile(dir .. "/" .. path, value)
					end
					git("add", "-f", "--", "notes/proof", "notes-other", ".gitignore")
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
				test.expect(git("ls-files", "--", "notes/proof")):toBe("")
				return true
			end)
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
