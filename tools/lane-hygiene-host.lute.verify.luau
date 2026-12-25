--!strict
local Bdd = require("@verify/src/bdd")
local LaneProcess = require("./lib/lane-process")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local hygiene = require("./lib/lane-hygiene-host")
local process = require("@std/process")

local function git(cwd: string, ...: string): string
	local result = process.run({ "git", ... }, { cwd = cwd })
	assert(result.ok, result.stderr)
	return result.stdout
end

local function base(root: string): (string, string)
	local repo = root .. "/primary"
	git(root, "init", "-qb", "main", repo)
	git(repo, "config", "user.name", "Test")
	git(repo, "config", "user.email", "test@example.com")
	return repo, repo .. "-worktrees"
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("lane hygiene on a real repository", function()
		it("cleans an idle squash landing and keeps live and conflicting lanes", function()
			Temporary.run(Temporary.root(), "execute-hygiene", function(root)
				local repo, trees = base(root)
				git(repo, "config", "merge.keep.driver", "true")
				fs.writeStringToFile(repo .. "/.gitattributes", "setting merge=keep\n")
				fs.writeStringToFile(repo .. "/setting", "base\n")
				git(repo, "add", ".")
				git(repo, "commit", "-qm", "base")
				for _, branch in { "squash", "active", "conflict" } do
					git(repo, "worktree", "add", "-qb", branch, trees .. "/" .. branch)
				end
				local squash = trees .. "/squash"
				for _, file in { "one", "two" } do
					fs.writeStringToFile(squash .. "/" .. file, file)
					git(squash, "add", file)
					git(squash, "commit", "-qm", file)
				end
				git(repo, "merge", "--squash", "squash")
				git(repo, "commit", "-qm", "both changes")
				fs.writeStringToFile(repo .. "/setting", "trunk edit\n")
				git(repo, "commit", "-qam", "advance trunk")
				local conflict = trees .. "/conflict"
				fs.writeStringToFile(conflict .. "/setting", "lane edit\n")
				git(conflict, "commit", "-qam", "keep for review")
				local lines: { string } = {}
				hygiene({ repo = repo, trunk = "main", lanesRoot = trees }, function(name: string): boolean
					return name == "active"
				end, function(line: string)
					table.insert(lines, line)
				end)
				local output = table.concat(lines, "\n")
				expect(output):toContain("REMOVED squash ")
				expect(output):toContain("UNLANDED conflict 1 ")
				expect(git(repo, "branch", "--list", "squash")):toBe("")
				expect(fs.exists(squash)):toBeFalsy()
				expect(fs.exists(trees .. "/active")):toBeTruthy()
				expect(fs.readFileToString(conflict .. "/setting")):toBe("lane edit\n")
				return true
			end)
		end)

		it("keeps a lane while a helper works in it or names it through a symlink", function()
			Temporary.run(Temporary.root(), "execute-live-lanes", function(root)
				local repo, alias = base(root)
				local lanes = root .. "/physical lanes"
				fs.createDirectory(lanes)
				assert(process.run({ "ln", "-s", "physical lanes", alias }).ok)
				git(repo, "commit", "--allow-empty", "-qm", "base")
				for _, branch in { "fix", "rebase", "idle" } do
					git(repo, "worktree", "add", "-qb", branch, "../physical lanes/" .. branch)
				end
				git(repo, "worktree", "add", "-qb", "snapshot", "../physical lanes/build cache/snapshot")
				assert(process.run({ "ln", "-s", "physical lanes/rebase", root .. "/handoff checkout" }).ok)
				fs.createDirectory(alias .. "/fix/subdir")
				local started = process.run({
					"/bin/sh",
					"-c",
					[[nohup sh -c 'sleep 300; :' helper -C '../../../handoff checkout' "$1" >/dev/null 2>&1 & echo $!]],
					"launch",
					string.rep("x", 2048),
				}, { cwd = alias .. "/fix/subdir" })
				local helper = assert(tonumber((started.stdout:gsub("%s", ""))))
				local function pass(): string
					local lines: { string } = {}
					hygiene({
						repo = repo,
						trunk = "main",
						lanesRoot = alias,
						extraManagedRoots = { "snapshots", "../physical lanes/build cache" },
					}, function(): boolean
						return false
					end, function(line: string)
						table.insert(lines, line)
					end)
					return table.concat(lines, "\n")
				end
				local ok, running = pcall(pass)
				LaneProcess.killTree(helper)
				assert(ok, running)
				expect(running):toContain("REMOVED idle ")
				for _, branch in { "fix", "rebase" } do
					expect(running:find("REMOVED " .. branch, 1, true)):toBeNil()
					expect(git(repo, "branch", "--list", branch)):toContain(branch)
				end
				local finished = pass()
				expect(finished):toContain("REMOVED fix ")
				expect(finished):toContain("REMOVED rebase ")
				expect(fs.exists(lanes .. "/build cache/snapshot/.git")):toBeTruthy()
				return true
			end)
		end)
	end)
end
