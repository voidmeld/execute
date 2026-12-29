--!strict
local Double = require("./test-double")
local Host = require("./test-host")
local fs = require("@std/fs")
local process = require("@std/process")
local spec = require("./spec")
local Batch = require("./lib/land-batch")
local Landing = require("./lib/landing")
local Peers = require("./lib/lane-peers")
local LandHost = require("./lib/land-host")
local Fixtures = require("./test-fixtures")
local runGit = Host.git(process.run)
return spec(function(_, expect, describe, inDirectory)
	describe("detached releases", function()
		inDirectory(
			"lands without waiting, coalesces a running release into one pending tip and records a held release",
			"detached-release",
			function(home)
				local git = runGit
				local origin, repo, trees = Fixtures.landingSandbox(git, home)
				local function lane(name: string)
					Host.worktree(git, fs.writeStringToFile, repo, trees, name)
				end
				local spawned: { string } = {}
				local alive: { [number]: boolean } = {}
				local hold: string? = nil
				local function host(): LandHost.Policy
					return {
						conflicts = {},
						timeout = Double.returns(120),
						summary = function(text)
							return text
						end,
						releaseRunning = function()
							error("a detached landing never waits for a release")
						end,
						releaseLog = function(config)
							return home .. "/logs/" .. (config.branch:match("[^/]+$") or "") .. ".log"
						end,
						releaseHold = function()
							return hold
						end,
						detach = {
							state = function()
								return home .. "/state"
							end,
							resume = function()
								return { "land" }
							end,
						},
					}
				end
				local deps: LandHost.Deps = {
					run = function(argv, options)
						if argv[1] == "/bin/sh" and argv[3] and argv[3]:find("echo $!", 1, true) then
							table.insert(spawned, argv[3])
							alive[4240 + #spawned] = true
							return { ok = true, exitcode = 0, stdout = tostring(4240 + #spawned) .. "\n", stderr = "" }
						end
						return process.run(argv, options)
					end,
					releaseRunning = function()
						error("a detached landing never waits for a release")
					end,
					interrupted = Double.returns(false),
					owner = function(pid)
						return if alive[pid] then "owner" .. pid else nil
					end,
				}
				local noPeers: Peers.Source = Host.quiet()
				local policy = Host.landing(home, "land.lock", repo, trees)
				policy.config = function(_, name: string, reason: string?): Landing.Config
					return {
						repo = repo,
						worktree = trees .. "/" .. name,
						branch = "work/" .. name,
						main = "main",
						remote = "origin",
						setup = { "true" },
						check = { "true" },
						release = if reason then { "ship", "sequence", reason } else { "git", "merge", "--ff-only" },
					}
				end
				policy.commands = function(config)
					return LandHost.new(host(), config, deps)
				end
				policy.peers = function(): Peers.Source
					return noPeers
				end
				local function land(name: string, reason: string?): Batch.Outcome
					lane(name)
					return Landing.run(policy, home, { { name = name, reason = reason } })
				end
				local function token(): string
					local record = fs.readFileToString(home .. "/state/running")
					return assert(record:match('"token":"([^"]+)"'))
				end
				local function finish(code: string)
					fs.writeStringToFile(home .. "/state/" .. token() .. ".status", code .. "\n")
				end
				local first = land("first", "Clearer errors")
				expect(first.landed):toEqual({ "first" })
				expect(first.held):toBe("release started: " .. home .. "/logs/first.log")
				expect(#spawned):toBe(1)
				expect(spawned[1]):toContain("'ship' 'sequence' 'Clearer errors' '" .. first.tip .. "'")
				expect(spawned[1]):toContain("exec 'land' 'release-done' '")
				expect(git(origin, "rev-parse", "main")):toBe(first.tip)
				expect(git(repo, "rev-parse", "HEAD")):toBe(first.tip)
				expect(fs.exists(trees .. "/first")):toBeFalsy()
				local second = land("second", "Faster search")
				expect(second.landed):toEqual({ "second" })
				expect(second.held):toContain("release pending: " .. second.tip)
				local third = land("third", "Clearer errors")
				local fourth = land("fourth")
				expect(fourth.held):toContain("release pending: " .. fourth.tip)
				expect(third.landed):toEqual({ "third" })
				expect(#spawned):toBe(1)
				expect(git(origin, "rev-parse", "main")):toBe(fourth.tip)
				expect(git(repo, "rev-parse", "HEAD")):toBe(first.tip)
				expect(fs.readFileToString(home .. "/state/pending")):toContain(fourth.tip)
				finish("0")
				local settled = Landing.settle(policy, home, token(), nil)
				expect(settled):toBe("release started: " .. home .. "/logs/fourth.log")
				expect(#spawned):toBe(2)
				expect(spawned[2]):toContain("'ship' 'sequence' 'Faster search; Clearer errors' '" .. fourth.tip .. "'")
				expect(git(repo, "rev-parse", "HEAD")):toBe(fourth.tip)
				expect(fs.exists(home .. "/state/pending")):toBeFalsy()
				hold = "stage refused"
				finish("1")
				local held = Landing.settle(policy, home, token(), nil)
				expect(held):toBe("release held: ship failed: stage refused (log " .. home .. "/logs/fourth.log)")
				expect(fs.exists(home .. "/state/running")):toBeFalsy()
				expect(git(origin, "rev-parse", "main")):toBe(fourth.tip)
				local ledger = fs.readFileToString(home .. "/state/releases")
				expect(ledger):toContain("PENDING " .. fourth.tip)
				expect(ledger):toContain("HELD " .. fourth.tip .. " release held: ship failed: stage refused")
				expect(Landing.settle(policy, home, "stale", nil)):toBe("STALE stale")
				local fifth = land("fifth", "Calmer queues")
				expect(fifth.held):toBe("release started: " .. home .. "/logs/fifth.log")
				alive[4243] = nil
				hold = nil
				local sixth = land("sixth")
				expect(sixth.held):toBe(nil)
				expect(#spawned):toBe(3)
				expect(git(repo, "rev-parse", "HEAD")):toBe(sixth.tip)
				expect(fs.readFileToString(home .. "/state/releases")):toContain(
					"HELD " .. fifth.tip .. " release held: ship failed (log"
				)
			end
		)
		inDirectory(
			"passes the batch size to precheck commands and still accepts four parameters",
			"precheck-batch-size",
			function(home)
				local origin, repo = home .. "/origin.git", home .. "/repo"
				local git = runGit
				Host.clone(git, home, origin, repo)
				git(repo, "commit", "--allow-empty", "-qm", "base")
				git(repo, "push", "-q", "origin", "HEAD:main")
				for _, name in { "a", "b", "c", "d" } do
					local tree = home .. "/" .. name
					git(repo, "worktree", "add", "-qb", "work/" .. name, tree)
					fs.writeStringToFile(tree .. "/" .. name, name)
					git(tree, "add", ".")
					git(tree, "commit", "-qm", name)
				end
				local sizes: { [string]: number } = {}
				local ran: { string } = {}
				local function policy(
					commands: (Landing.Config, string, { string }, string, number?) -> { { string } }
				): Landing.Policy
					return {
						precheck = { pool = { directory = home .. "/slots", limit = 1 }, commands = commands },
						config = function(_, name)
							return {
								repo = repo,
								worktree = home .. "/" .. name,
								branch = "work/" .. name,
								main = "main",
								remote = "origin",
								setup = { "true" },
								check = { "true" },
								release = { "true" },
							}
						end,
						commands = function(): Peers.Commands
							return {
								run = function(argv, cwd): Peers.Result
									if argv[1] == "static" or argv[1] == "isolated" then
										table.insert(ran, table.concat(argv, " "))
										return { exitcode = 0, stdout = "", stderr = "" }
									end
									return process.run(argv, { cwd = cwd })
								end,
								releaseRunning = Double.returns(false),
								waitForPoll = function() end,
							}
						end,
						peers = function(): Peers.Source
							return Host.quiet()
						end,
						lock = function()
							return home .. "/lock"
						end,
						queue = function()
							return home .. "/queue"
						end,
						progress = function() end,
					}
				end
				local sized = policy(function(_, name, _, _, batchSize)
					sizes[name] = assert(batchSize)
					local commands = { { "static", name } }
					if batchSize > 1 then
						table.insert(commands, { "isolated", name })
					end
					return commands
				end)
				local function land(source: Landing.Policy, ...: string)
					local ok, message = Landing.command(source, home, { "land", ... })
					assert(ok, message)
				end
				land(sized, "enqueue", "a")
				expect(sizes):toEqual({ a = 1 })
				land(sized, "a")
				expect(sizes):toEqual({ a = 1 })
				expect(ran):toEqual({ "static a", "static a" })
				table.clear(sizes)
				table.clear(ran)
				land(sized, "--", "b", "", "c", "", "b", "")
				expect(sizes):toEqual({ b = 2, c = 2 })
				table.sort(ran)
				expect(ran):toEqual({ "isolated b", "isolated c", "static b", "static c" })
				table.clear(ran)
				local function fourParameters(
					_: Landing.Config,
					name: string,
					paths: { string },
					base: string
				): { { string } }
					expect(paths):toEqual({ name })
					expect(#base):toBe(40)
					return { { "static", name } }
				end
				land(policy(fourParameters), "d")
				expect(ran):toEqual({ "static d" })
			end
		)
	end)
end)
