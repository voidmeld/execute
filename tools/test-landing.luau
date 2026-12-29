--!strict
local Double = require("./test-double")
local Fixtures = require("./test-fixtures")
local Host = require("./test-host")
local Landing = require("./lib/landing")
local Peers = require("./lib/lane-peers")
local Queue = require("./lib/land-queue")
local fs = require("@std/fs")
local process = require("@std/process")
local Landings = {}
function Landings.execute(argv: { string }, cwd: string): Peers.Result
	return process.run(argv, { cwd = cwd })
end
function Landings.result(exitcode: number, stdout: string?): Peers.Result
	return { exitcode = exitcode, stdout = stdout or "", stderr = "" }
end
function Landings.config(repo: string, worktree: string, branch: string): Landing.Config
	return {
		repo = repo,
		worktree = worktree,
		branch = branch,
		main = "main",
		remote = "origin",
		setup = { "true" },
		check = { "true" },
		release = { "git", "merge", "--ff-only" },
	}
end
function Landings.connect(policy: Landing.Policy, run: index<Peers.Commands, "run">): Peers.Commands
	local commands = Host.commands(run)
	policy.commands = Double.returns(commands)
	policy.peers = Host.quiet
	return commands
end
function Landings.sandbox(git: Host.Git, home: string, lanes: { string }): (string, string, string)
	local origin, repo, trees = Fixtures.landingSandbox(git, home)
	for _, lane in lanes do
		Host.worktree(git, fs.writeStringToFile, repo, trees, lane)
	end
	return origin, repo, trees
end
function Landings.emptyTrunk(git: Host.Git, home: string): (string, string)
	local origin, repo = home .. "/origin.git", home .. "/repo"
	Host.clone(git, home, origin, repo)
	git(repo, "commit", "-q", "--allow-empty", "-m", "base")
	git(repo, "push", "-q", "origin", "HEAD:main")
	return origin, repo
end
function Landings.lane(git: Host.Git, repo: string, tree: string, lane: string, file: string, start: string?)
	git(repo, "worktree", "add", "-q", "-b", "work/" .. lane, tree, start or "HEAD")
	fs.writeStringToFile(tree .. "/" .. file, file)
	git(tree, "add", ".")
	git(tree, "commit", "-qm", file)
end
function Landings.names(entries: { Queue.Request }): string
	local names: { string } = {}
	for _, entry in entries do
		table.insert(names, entry.name)
	end
	return table.concat(names, " ")
end
function Landings.reasons(entries: { Queue.Request }): string
	local reasons: { string } = {}
	for _, entry in entries do
		table.insert(reasons, entry.name .. "/" .. (entry.reason or ""))
	end
	return table.concat(reasons, " ")
end
function Landings.lander(batches: { string }): Queue.Land
	return function(_, entries: { Queue.Request })
		local results: { string } = {}
		for _, entry in entries do
			table.insert(results, "LANDED " .. entry.name .. " abc")
		end
		table.insert(batches, Landings.names(entries))
		return table.concat(results, "\n")
	end
end
return Landings
