--!strict
local Double = require("./test-double")
local fs = require("@std/fs")
local process = require("@std/process")
local spec = require("./spec")
local Failure = require("./lib/land-failure")
local Landing = require("./lib/landing")
local Conflicts = require("./lib/land-conflicts")
local Peers = require("./lib/lane-peers")
return spec(function(it, expect, describe, inDirectory)
	describe("reviewed landings", function()
		inDirectory(
			"drops only ignored evidence from the index and refuses mixed conflicts before writing",
			"evidence",
			function(dir)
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
				expect(run({ "git", "merge", "lane" }).ok):toBeFalsy()
				local original = git("ls-files", "-u")
				expect(pcall(function()
					return Conflicts.resolve({ evidenceDir = "notes" }, dir, run)
				end)):toBeFalsy()
				expect(git("ls-files", "-u")):toBe(original)
				git("checkout", "--ours", "--", "notes-other")
				git("add", "notes-other")
				expect(Conflicts.resolve({ evidenceDir = "notes" }, dir, run)):toBeTruthy()
				expect(git("ls-files", "--", "notes")):toBe("")
				expect(fs.exists(dir .. "/notes/contact [phone].md")):toBeFalsy()
			end
		)
		inDirectory("unions conflicting backlog hunks and refuses any other conflict", "backlog", function(dir)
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
			git("add", ".")
			git("commit", "-qm", "base")
			git("switch", "-qc", "work")
			write("queue.md", "lane\nshared\n")
			git("commit", "-qam", "lane change")
			git("switch", "trunk")
			write("queue.md", "trunk\nshared\n")
			git("commit", "-qam", "upstream change")
			git("switch", "work")
			expect(run({ "git", "rebase", "trunk" }).ok):toBeFalsy()
			local none: Conflicts.Policy = {}
			expect(pcall(Conflicts.resolve, none, dir, run)):toBeFalsy()
			expect(Conflicts.resolve({ backlog = "queue.md" }, dir, run)):toBeTruthy()
			expect(fs.readFileToString(dir .. "/queue.md")):toBe("trunk\nlane\nshared\n")
		end)
		it("recognizes the physical checkout root and excludes neighboring sessions", function()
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
			expect(source.helpers()):toEqual({ a = true, c = true })
			local peers = source.processes()
			expect(#peers):toBe(2)
			for _, peer in peers do
				expect(peer.pid == 4 or peer.pid == 6):toBeTruthy()
			end
		end)
		it("pauses configured workers in a lane worktree whatever session started them", function()
			local policy: Peers.Policy = { helpers = { "^helper " }, resources = {}, workers = { "^lute " } }
			local source = Peers.source(policy, "/work", 3, function()
				return "3 1 S Fri Nov 27 01:02:03 2026 lute coordinator\n"
					.. "10 1 S Fri Nov 27 01:02:03 2026 session\n"
					.. "11 10 S Fri Nov 27 01:02:03 2026 lute checks\n"
					.. "12 10 S Fri Nov 27 01:02:03 2026 lute elsewhere\n"
					.. "13 11 S Fri Nov 27 01:02:03 2026 git status\n"
					.. "14 3 S Fri Nov 27 01:02:03 2026 lute own check\n"
			end, function(pid)
				return if pid == 12 then "/home" else "/work/a"
			end, function()
				return nil, nil
			end, function()
				error("unexpected signal")
			end)
			expect(source.helpers()):toEqual({})
			local paused: { number } = {}
			for _, peer in source.processes() do
				table.insert(paused, peer.pid)
			end
			table.sort(paused)
			expect(paused):toEqual({ 11, 13 })
			policy.workers = nil
			expect(#Peers.source(policy, "/work", 3, function()
				return "3 1 S Fri Nov 27 01:02:03 2026 lute coordinator\n"
					.. "11 1 S Fri Nov 27 01:02:03 2026 lute checks\n"
			end, function()
				return "/work/a"
			end, function()
				return nil, nil
			end, function()
				error("unexpected signal")
			end).processes()):toBe(0)
		end)
		it("resumes acquired peers in reverse order after a failed check", function()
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
			expect(ok):toBeFalsy()
			expect(order):toEqual({ 7, 8, -8, -7 })
		end)
		inDirectory(
			"queues only a summarized lane and parks its claim marker until landing fails",
			"landing-report",
			function(dir)
				local reports: { [string]: string } = {}
				local policy: Landing.Policy = {
					config = function()
						return {
							repo = dir,
							worktree = dir,
							branch = "work/x",
							main = "main",
							remote = "origin",
							setup = {},
							check = {},
						}
					end,
					lock = function()
						return dir .. "/lock"
					end,
					queue = function()
						return dir .. "/queue"
					end,
					commands = function()
						error("unexpected host")
					end,
					peers = function()
						error("unexpected peers")
					end,
					report = function(_, lane)
						return reports[lane]
					end,
					markers = function(repo)
						return { claimed = repo .. "/doing", landing = repo .. "/landing" }
					end,
					progress = function() end,
				}
				local function enqueue(lane: string): (boolean, string)
					return Landing.command(policy, dir, { "land", "enqueue", lane })
				end
				fs.createDirectory(dir .. "/doing")
				for _, lane in { "missing", "good" } do
					fs.writeStringToFile(dir .. "/doing/" .. lane .. ".txt", "brief\n")
				end
				local ok, message = enqueue("missing")
				expect(ok):toBe(false)
				expect(message):toContain("FAIL missing: full output in")
				expect(message):toContain("no report")
				expect(fs.exists(dir .. "/doing/missing.txt")):toBe(true)
				reports.short = "Verdict: ready\nCommits: a1\nWork was done.\n"
				ok, message = enqueue("short")
				expect(ok):toBe(false)
				expect(message):toContain("one Checks: line")
				reports.good =
					"Verdict: ready\nCommits: a1\nChecks: spec 0\nFrames: none\nUnproven: none\nNext: land\n\nDetail.\n"
				ok, message = enqueue("good")
				expect(ok):toBe(true)
				expect(message):toContain("QUEUED")
				expect(fs.exists(dir .. "/doing/good.txt")):toBe(false)
				expect(fs.readFileToString(dir .. "/landing/good.txt")):toBe("brief\n")
				ok, message = Landing.command(policy, dir, { "land", "hold", "good" })
				expect(ok):toBe(true)
				expect(message:match("^HOLD %d+%-good: it lands alone in the next batch")):toBeTruthy()
				ok, message = Landing.command(policy, dir, { "land", "front", "good" })
				expect(ok):toBe(true)
				expect(message:match("^FRONT %d+%-good: ")):toBeTruthy()
				ok, message = Landing.command(policy, dir, { "land", "front", "missing" })
				expect(ok):toBe(false)
				expect(message):toBe("FAIL missing: missing is not in the landing queue")
				ok, message = Landing.command(policy, dir, { "land", "hold" })
				expect(ok):toBe(false)
				expect(message):toBe(Landing.USAGE)
				ok, message = Landing.command(policy, dir, { "land", "--", "good", "" })
				expect(ok):toBe(false)
				expect(message):toContain("FAIL good:")
				expect(fs.readFileToString(dir .. "/doing/good.txt")):toBe("brief\n")
				expect(fs.exists(dir .. "/landing/good.txt")):toBe(false)
			end
		)
	end)
	describe("enqueue checks", function()
		inDirectory(
			"refuses a lane whose worktree holds sed backup files beside tracked files",
			"landing-strays",
			function(dir)
				local tree = dir .. "/tree"
				fs.createDirectory(tree, { makeParents = true })
				local function git(argv: { string }, cwd: string): string
					local result = process.run(argv, { cwd = cwd })
					assert(result.ok, result.stderr)
					return result.stdout
				end
				git({ "git", "init", "-q", "-b", "main" }, tree)
				git({ "git", "config", "user.name", "Fixture" }, tree)
				git({ "git", "config", "user.email", "fixture@example.invalid" }, tree)
				local files: { [string]: string } =
					{ ["src/a.luau"] = "return 1\n", ["docs/b.md"] = "# B\n", ["docs/b.md-e"] = "# Old B\n" }
				for name, text in files do
					fs.createDirectory(tree .. "/" .. assert(name:match("^(.*)/[^/]+$")), { makeParents = true })
					fs.writeStringToFile(tree .. "/" .. name, text)
				end
				git({ "git", "add", "-A" }, tree)
				git({ "git", "commit", "-q", "-m", "base" }, tree)
				fs.writeStringToFile(tree .. "/src/a.luau-e", "return 0\n")
				fs.writeStringToFile(tree .. "/src/new-e", "unrelated\n")
				expect(Landing.strays(git, tree)):toEqual({ "docs/b.md-e", "src/a.luau-e" })
				local policy: Landing.Policy = {
					config = function()
						return {
							repo = dir,
							worktree = tree,
							branch = "main",
							main = "main",
							remote = "origin",
							setup = {},
							check = {},
						}
					end,
					lock = function()
						return dir .. "/lock"
					end,
					queue = function()
						return dir .. "/queue"
					end,
					commands = function()
						error("unexpected host")
					end,
					peers = function()
						error("unexpected peers")
					end,
					git = git,
				}
				local ok, message = Landing.command(policy, dir, { "land", "enqueue", "lane" })
				expect(ok):toBe(false)
				expect(message):toBe(
					"FAIL lane: stray sed backup files beside tracked files in "
						.. tree
						.. ": docs/b.md-e, src/a.luau-e; remove them from the worktree and the lane's commits, then enqueue again"
				)
				expect(fs.exists(dir .. "/queue")):toBe(false)
				fs.remove(tree .. "/src/a.luau-e")
				git({ "git", "rm", "-q", "docs/b.md-e" }, tree)
				git({ "git", "commit", "-q", "-m", "drop backup" }, tree)
				ok, message = Landing.command(policy, dir, { "land", "enqueue", "lane" })
				expect(ok):toBe(true)
				expect(message):toContain("QUEUED")
			end
		)
	end)
	describe("failure names", function()
		it("names the failing shards and cases first and points at the full output", function()
			local detail = "lute guardrails --shards a,b: [a]\nnoise\n✗ first case (1.25ms)\n  expected 1\n"
				.. "✗ second case (0.50ms)\n✗ first case (1.00ms)\nShard a failed: exit 1\nShard b failed: exit 1\n"
			local names = Failure.names(detail)
			expect(names.shards):toEqual({ "a", "b" })
			expect(names.cases):toEqual({ "first case", "second case" })
			expect(Failure.summary(detail, "/logs/x.log")):toBe(
				"failed shards a, b; failed cases first case | second case; full output in /logs/x.log"
			)
			expect(Failure.summary("rebase conflict\nin x", "/logs/x.log")):toBe(
				"full output in /logs/x.log; rebase conflict in x"
			)
			local many = ""
			for index = 1, 6 do
				many ..= ("✗ case %d (1.00ms)\n"):format(index)
			end
			expect(Failure.summary(many, nil)):toBe("failed cases case 1 | case 2 | case 3 | case 4 and 2 more")
			expect(
				Failure.names(
					"case opens: failed expected a panel\n"
						.. "case src/panel.verify.luau::opens: failed expected a panel\n"
						.. "case src/input.verify.luau::handles keys: timed_out after 1s\n"
						.. "case src/menu.verify.luau::closes: passed \n"
				).cases
			):toEqual({ "src/panel.verify.luau::opens", "src/input.verify.luau::handles keys" })
		end)
		it("names each failing shard with the cases printed before its failure line", function()
			local many = "[c]\n"
			for index = 1, 6 do
				many ..= ("✗ case %d (1.00ms)\n"):format(index)
			end
			local detail = "lute guardrails --shards a,b,c,d: [a]\n✗ first case (1.25ms)\n  expected 1\n"
				.. "✗ first case (1.00ms)\nShard a failed: exit 1\n[d]\npassed shard d (3/3)\nShard b failed: timed out\n"
				.. many
				.. "Shard c failed: exit 1\n"
			expect(Failure.shardLines(detail)):toEqual({
				"failed shard a: exit 1; cases first case",
				"failed shard b: timed out",
				"failed shard c: exit 1; cases case 1 | case 2 | case 3 | case 4 and 2 more",
			})
			expect(Failure.shardLines("rebase conflict in x")):toEqual({})
		end)
		inDirectory("keeps the full failed output in a log the result line names", "failure-log", function(dir)
			local output = "guardrail noise\n✗ the failing case (2.00ms)\nShard home-tools failed: exit 1\n"
			local quiet: Peers.Source = {
				processes = function()
					return {}
				end,
				pause = Double.returns(nil),
			}
			local policy: Landing.Policy = {
				config = function()
					return {
						repo = dir,
						worktree = dir,
						branch = "work/x",
						main = "main",
						remote = "origin",
						setup = {},
						check = {},
					}
				end,
				lock = function()
					return dir .. "/lock"
				end,
				queue = function()
					return dir .. "/queue"
				end,
				commands = function()
					return {
						run = function(): Peers.Result
							return { exitcode = 1, stdout = output, stderr = "waiting for slots" }
						end,
						releaseRunning = Double.returns(false),
						waitForPoll = function() end,
					}
				end,
				peers = function()
					return quiet
				end,
			}
			local written: { string } = {}
			policy.progress = function(line: string)
				table.insert(written, line)
			end
			local ok, message = Landing.command(policy, dir, { "land", "broken" })
			expect(ok):toBe(false)
			expect(message):toContain("FAIL broken: failed shards home-tools; failed cases the failing case; ")
			expect(written):toEqual({ message })
			local log = assert(message:match("full output in (%S+)"))
			expect(fs.readFileToString(log)):toContain(output)
			expect(fs.readFileToString(log)):toContain("waiting for slots")
			expect(select(2, message:gsub("\n", ""))):toBe(0)
		end)
	end)
end)
