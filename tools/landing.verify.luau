--!strict
local Double = require("./test-double")
local Host = require("./test-host")
local fs = require("@std/fs")
local process = require("@std/process")
local spec = require("./spec")
local Landing = require("./lib/landing")
local Peers = require("./lib/lane-peers")
local Fixtures = require("./test-fixtures")
local runGit = Host.git(process.run)
return spec(function(_, expect, describe, inDirectory)
	describe("reviewed landings", function()
		inDirectory(
			"rebases reviewed worktrees onto one tip, pushes once and restores the failing lane",
			"batch-landing",
			function(home)
				local git = runGit
				local origin, repo, trees = Fixtures.landingSandbox(git, home)
				local originals: { [string]: string } = {}
				for _, name in { "good", "bad", "also" } do
					Host.worktree(git, fs.writeStringToFile, repo, trees, name)
					originals[name] = git(trees .. "/" .. name, "rev-parse", "HEAD")
				end
				local releases: { string } = {}
				local checked: { string } = {}
				local policy = Host.landing(home, "land.lock", repo, trees)
				local groupsConfig: index<Landing.Policy, "groups"> = {
					rules = { { pattern = "^bad$", groups = { "shared", "reject" } } },
					named = function(_, lane)
						return { lane, "shared" }
					end,
					command = function(group)
						table.insert(checked, group)
						return { "test", group, "!=", "reject" }
					end,
				}
				policy.groups = groupsConfig
				policy.config = function(_, lane: string, reason: string?): Landing.Config
					return {
						repo = repo,
						worktree = trees .. "/" .. lane,
						branch = "work/" .. lane,
						main = "main",
						remote = "origin",
						setup = { "true" },
						check = { "true" },
						release = if reason
							then { "/bin/sh", "-c", 'test "$0" != Refused && echo "$0" >>../released', reason }
							else { "git", "merge", "--ff-only" },
					}
				end
				local commands = Host.commands(function(argv, cwd)
					if argv[1] == "/bin/sh" and argv[3]:find("released", 1, true) then
						table.insert(releases, argv[4])
					end
					local result = process.run(argv, { cwd = cwd })
					return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
				end)
				local outcome = Landing.run(policy, home, {
					{ name = "good", reason = "Clearer errors" },
					{ name = "bad", reason = "Broken" },
					{ name = "also" },
				}, commands, Host.quiet())
				expect(outcome.landed):toEqual({ "good", "also" })
				expect(outcome.failed.bad):toContain("test reject != reject")
				expect(table.concat(checked, " ")):toBe(
					"good shared bad also reject bad shared reject good shared also"
				)
				expect(releases):toEqual({ "Clearer errors" })
				expect(git(origin, "rev-parse", "main")):toBe(outcome.tip)
				expect(fs.exists(trees .. "/good")):toBeFalsy()
				expect(fs.exists(trees .. "/also")):toBeFalsy()
				expect(git(trees .. "/bad", "rev-parse", "HEAD")):toBe(originals.bad)
				expect(git(origin, "show", "main:also")):toBe("also")
				git(repo, "worktree", "add", "-q", "-b", "work/late", trees .. "/late", outcome.tip)
				fs.writeStringToFile(trees .. "/late/late", "late\n")
				git(trees .. "/late", "add", ".")
				git(trees .. "/late", "commit", "-qm", "late")
				local held =
					Landing.run(policy, home, { { name = "late", reason = "Refused" } }, commands, Host.quiet())
				expect(held.landed):toEqual({ "late" })
				expect(held.held):toContain("release held: ")
				expect(git(origin, "rev-parse", "main")):toBe(held.tip)
				expect(fs.exists(trees .. "/late")):toBeFalsy()
				expect(git(repo, "branch", "--list", "work/late")):toBe("")
				expect(releases):toEqual({ "Clearer errors", "Refused" })
			end
		)
		inDirectory(
			"pushes nothing when setup or the check changes the lane, the check is killed or a push fails",
			"landing-refusals",
			function(home)
				local git = runGit
				local origin, repo, lane = home .. "/origin.git", home .. "/repo", home .. "/lane"
				Host.clone(git, home, origin, repo)
				git(repo, "commit", "-q", "--allow-empty", "-m", "base")
				git(repo, "push", "-q", "origin", "HEAD:main")
				git(repo, "worktree", "add", "-q", "-b", "work/lane", lane, "main")
				git(lane, "commit", "-q", "--allow-empty", "-m", "change")
				local reviewed, trunk = git(lane, "rev-parse", "HEAD"), git(origin, "rev-parse", "main")
				local setup, check = "true", "true"
				local policy = Host.landing(home, "land.lock", repo, home)
				policy.config = function(): Landing.Config
					return {
						repo = repo,
						worktree = lane,
						branch = "work/lane",
						main = "main",
						remote = "origin",
						setup = { "/bin/sh", "-c", setup },
						check = { "/bin/sh", "-c", check },
						release = { "git", "merge", "--ff-only" },
					}
				end
				local function land(): Landing.Outcome
					return Landing.run(policy, home, { { name = "lane" } }, {
						run = function(argv, cwd)
							return process.run(argv, { cwd = cwd })
						end,
						releaseRunning = Double.returns(false),
						waitForPoll = function() end,
					}, Host.quiet())
				end
				local function refused(problem: string)
					local outcome = land()
					expect(outcome.landed):toEqual({})
					expect(outcome.failed.lane):toContain(problem)
					expect(git(origin, "rev-parse", "main")):toBe(trunk)
					expect(git(lane, "symbolic-ref", "--short", "HEAD")):toBe("work/lane")
				end
				setup = "echo stray >stray"
				refused("worktree has changes")
				fs.remove(lane .. "/stray")
				setup, check = "true", "git commit -q --allow-empty -m unchecked"
				refused("check changed the batch commit")
				git(lane, "reset", "-q", "--hard", reviewed)
				check = "kill -KILL $$"
				refused("ended by signal 9")
				check = "true"
				local hooks = home .. "/closed"
				fs.createDirectory(hooks)
				fs.writeStringToFile(hooks .. "/pre-receive", "#!/bin/sh\necho closed >&2\nexit 1\n")
				assert(process.run({ "chmod", "+x", hooks .. "/pre-receive" }).ok)
				git(origin, "config", "core.hooksPath", hooks)
				refused("closed")
				expect(git(lane, "rev-parse", "HEAD")):toBe(reviewed)
				git(origin, "config", "--unset", "core.hooksPath")
				expect(land().landed):toEqual({ "lane" })
				expect(git(origin, "rev-parse", "main")):toBe(reviewed)
			end
		)
		inDirectory(
			"keeps the fetched trunk tip when another fetch rewrites FETCH_HEAD mid-batch",
			"landing-fetch-head-race",
			function(home)
				local git = runGit
				local origin, repo, tree = home .. "/origin.git", home .. "/repo", home .. "/tree"
				Fixtures.gitRepo(git, home, origin, repo)
				git(repo, "switch", "-qc", "decoy")
				fs.writeStringToFile(repo .. "/decoy", "decoy\n")
				git(repo, "add", ".")
				git(repo, "commit", "-qm", "decoy")
				git(repo, "push", "-q", "origin", "HEAD:decoy")
				git(repo, "switch", "-q", "main")
				local trunk = git(repo, "rev-parse", "HEAD")
				git(repo, "worktree", "add", "-q", "-b", "work/lane", tree, "main")
				fs.writeStringToFile(tree .. "/lane", "lane\n")
				git(tree, "add", ".")
				git(tree, "commit", "-qm", "lane")
				local raced = false
				local commands = Host.commands(function(argv, cwd)
					local result = process.run(argv, { cwd = cwd })
					if
						argv[1] == "git"
						and argv[2] == "fetch"
						and argv[#argv] == "+refs/heads/main:refs/execute/landing/trunk"
					then
						local interloper = process.run(
							{ "git", "fetch", "--no-tags", "--", "origin", "refs/heads/decoy" },
							{ cwd = repo }
						)
						assert(interloper.ok, interloper.stderr)
						raced = true
					end
					return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
				end)
				local policy = Host.landing(home, "land.lock", repo, home, tree)
				local groupsConfig: index<Landing.Policy, "groups"> = {
					rules = {},
					named = function(_repo: string, _lane: string): { string }
						return {}
					end,
					command = function()
						return { "true" }
					end,
				}
				policy.groups = groupsConfig
				policy.commands = function()
					return commands
				end
				policy.peers = function(): Peers.Source
					return {
						processes = function(): { { pid: number, command: string } }
							return {}
						end,
						pause = function(_pid: number): (() -> ())?
							return nil
						end,
					}
				end
				local outcome = Landing.run(policy, home, { { name = "lane" } }, commands, Host.quiet())
				expect(raced):toBe(true)
				expect(outcome.landed):toEqual({ "lane" })
				expect(git(origin, "rev-parse", "main~1")):toBe(trunk)
				expect(git(origin, "ls-tree", "-r", "--name-only", "main"):find("decoy", 1, true)):toBe(nil)
				expect(git(origin, "show", "main:lane")):toBe("lane")
			end
		)
		inDirectory(
			"adds groups impacted by the candidate's changed paths and runs the adopter's merged commands",
			"impacted-landing",
			function(home)
				local git = runGit
				local origin, repo, trees = Fixtures.landingSandbox(git, home)
				for _, name in { "ui", "core" } do
					Host.worktree(git, fs.writeStringToFile, repo, trees, name)
				end
				local asked: { string } = {}
				local merged: { string } = {}
				local policy = Host.landing(home, "land.lock", repo, trees)
				local groupsConfig: index<Landing.Policy, "groups"> = {
					rules = {},
					named = function(_, lane)
						return { lane }
					end,
					command = function()
						error("merged commands replace per-group commands")
					end,
					impacted = function(worktree, paths, from, tip)
						expect(git(worktree, "diff", "--no-renames", "--name-only", from, tip)):toBe(
							table.concat(paths, "\n")
						)
						expect(fs.exists(worktree .. "/base")):toBeTruthy()
						table.insert(asked, table.concat(paths, ","))
						return if table.find(paths, "core") then { "deep", "ui" } else {}
					end,
					commands = function(groups)
						local joined = table.concat(groups, ",")
						table.insert(merged, joined)
						return { { "true" }, { "/bin/sh", "-c", 'case "$0" in *deep*) exit 1;; esac', joined } }
					end,
				}
				policy.groups = groupsConfig
				local commands = Host.commands(function(argv, cwd)
					local result = process.run(argv, { cwd = cwd })
					return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
				end)
				local outcome =
					Landing.run(policy, home, { { name = "ui" }, { name = "core" } }, commands, Host.quiet())
				expect(outcome.landed):toEqual({ "ui" })
				expect(outcome.failed.core):toContain("core,deep,ui")
				expect(asked[1]):toBe("core,ui")
				expect(merged[1]):toBe("ui,core,deep")
				expect(table.find(merged, "ui")):toBeTruthy()
				expect(git(origin, "show", "main:ui")):toBe("ui")
			end
		)
		inDirectory(
			"streams each step and result line and rechecks only the groups the remaining lanes impact",
			"streamed-landing",
			function(home)
				local git = runGit
				local origin, repo, trees = Fixtures.landingSandbox(git, home)
				for _, name in { "a", "b" } do
					Host.worktree(git, fs.writeStringToFile, repo, trees, name)
				end
				local written: { string } = {}
				local quiet: Peers.Source = Host.quiet()
				local commands = Host.commands(function(argv, cwd)
					if argv[1] == "/bin/sh" then
						table.insert(written, "group " .. argv[4])
					end
					local result = process.run(argv, { cwd = cwd })
					return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
				end)
				local policy = Host.landing(home, "land.lock", repo, trees)
				local groupsConfig: index<Landing.Policy, "groups"> = {
					rules = {},
					named = function(_, lane)
						return if lane == "a" then { "a", "flaky" } else { lane }
					end,
					command = function(group)
						return {
							"/bin/sh",
							"-c",
							'test "$0" != flaky || test -f ../flaked || { touch ../flaked; echo "Shard flaky failed: exit 1"; exit 1; }',
							group,
						}
					end,
				}
				policy.groups = groupsConfig
				policy.progress = function(line: string)
					table.insert(written, line)
				end
				policy.commands = function()
					return commands
				end
				policy.peers = function(): Peers.Source
					return quiet
				end
				local ok, message = Landing.command(policy, home, { "land", "--", "a", "", "b", "" })
				expect(ok):toBe(true)
				local groups: { string } = {}
				local landedA, ranB, landedB = 0, 0, 0
				for index, line in written do
					local group = line:match("^group (%S+)$")
					if group then
						table.insert(groups, group)
					end
					landedA = if line:find("^LANDED a ") then index else landedA
					ranB = if line == "group b" then index else ranB
					landedB = if line:find("^LANDED b ") then index else landedB
				end
				expect(table.concat(groups, " ")):toBe("a flaky a flaky b")
				expect(landedA > 0 and landedA < ranB and ranB < landedB):toBe(true)
				local text = table.concat(written, "\n")
				expect(text):toContain("failed groups flaky map to a")
				expect(text):toContain("check failed for a, b; suspects a are checked alone before b")
				expect(text:find("%d%d:%d%d:%d%dZ check b at %x+ since %x+")):toBeTruthy()
				expect(text:find("%d%d:%d%d:%d%dZ failed groups flaky: failed shards flaky")):toBeTruthy()
				local tipA = assert(message:match("LANDED a (%x+)"))
				local tipB = assert(message:match("LANDED b (%x+)"))
				expect(tipA ~= tipB):toBe(true)
				expect(git(origin, "rev-parse", "main")):toBe(tipB)
				expect(git(origin, "rev-parse", "main~1")):toBe(tipA)
			end
		)
		inDirectory(
			"attributes a merged group failure to the shard its long output names, not its command text",
			"shard-attribution",
			function(home)
				local git = runGit
				local origin, repo, trees = Fixtures.landingSandbox(git, home)
				for _, name in { "a", "b" } do
					Host.worktree(git, fs.writeStringToFile, repo, trees, name)
				end
				local script = ': Shard a failed: is never printed; IFS=,; for group in $0; do echo "[$group]"; i=0; '
					.. "while [ $i -lt 40 ]; do "
					.. 'echo "$group journey $i passed and unchanged"; i=$((i+1)); done; '
					.. 'if [ "$group" = b ]; then echo "✗ $group journey › keeps the long case name (1.00ms)"; '
					.. 'echo "    expected the gate"; echo "Shard $group failed: exit 1"; failed=1; fi; done; exit ${failed:-0}'
				local written: { string } = {}
				local quiet: Peers.Source = Host.quiet()
				local commands = Host.commands(function(argv, cwd)
					local result = process.run(argv, { cwd = cwd })
					return { stdout = result.stdout, stderr = result.stderr, exitcode = result.exitcode }
				end)
				local policy = Host.landing(home, "land.lock", repo, trees)
				local groupsConfig: index<Landing.Policy, "groups"> = {
					rules = {},
					named = function(_, lane)
						return { lane }
					end,
					command = function()
						error("merged commands replace per-group commands")
					end,
					commands = function(groups)
						return { { "/bin/sh", "-c", script, table.concat(groups, ",") } }
					end,
				}
				policy.groups = groupsConfig
				policy.progress = function(line: string)
					table.insert(written, line)
				end
				policy.commands = function()
					return commands
				end
				policy.peers = function(): Peers.Source
					return quiet
				end
				local ok, message = Landing.command(policy, home, { "land", "--", "a", "", "b", "" })
				expect(ok):toBe(false)
				local text = table.concat(written, "\n")
				expect(text):toContain("failed groups b map to b")
				expect(text):toContain("check failed for a, b; suspects b are checked alone before a")
				expect(text):toContain("failed shard b: exit 1; cases b journey › keeps the long case name")
				expect(text:find("no lane is attributed", 1, true)):toBe(nil)
				expect(message):toContain("failed cases b journey › keeps the long case name; full output in ")
				local log = assert(message:match("full output in (%S+)"))
				local recorded = fs.readFileToString(log)
				expect(recorded):toContain("[b]\nb journey 0 passed and unchanged")
				expect(recorded):toContain("    expected the gate\nShard b failed: exit 1")
				expect(git(origin, "show", "main:a")):toBe("a")
			end
		)
	end)
end)
