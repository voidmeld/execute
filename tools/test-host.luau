--!strict
local Ops = require("./lib/ops-util")
local process = require("@std/process")
local Landing = require("./lib/landing")
local Peers = require("./lib/lane-peers")
local Host = {}
export type Git = (string, ...string) -> string
function Host.git(run: typeof(process.run), unsigned: boolean?): Git
	return function(cwd: string, ...: string): string
		if unsigned then
			return Ops.gitRun(run, cwd, "-c", "commit.gpgSign=false", ...)
		end
		return Ops.gitRun(run, cwd, ...)
	end
end
function Host.author(run: typeof(process.run)): Git
	return function(cwd: string, ...: string): string
		local name, email = "user.name=Fixture", "user.email=fixture@example.invalid"
		return Ops.gitRun(run, cwd, "-c", "core.hooksPath=/dev/null", "-c", name, "-c", email, ...)
	end
end
function Host.trunk(run: Git, repo: string)
	local function git(...: string): string
		return run(repo, ...)
	end
	git("init", "-q", "-b", "trunk")
	git("config", "user.name", "Fixture")
	git("config", "user.email", "fixture@example.invalid")
	git("commit", "-q", "--allow-empty", "-m", "base")
	return git
end
function Host.clone(git: Git, home: string, origin: string, repo: string)
	git(home, "init", "-q", "--bare", "-b", "main", origin)
	git(home, "clone", "-q", origin, repo)
	git(repo, "config", "user.name", "Fixture")
	git(repo, "config", "user.email", "fixture@example.invalid")
end
function Host.seed(git: Git, write: (string, string) -> (), repo: string)
	write(repo .. "/base", "base\n")
	git(repo, "add", ".")
	git(repo, "commit", "-qm", "base")
	git(repo, "push", "-q", "origin", "HEAD:main")
end
function Host.worktree(git: Git, write: (string, string) -> (), repo: string, trees: string, name: string)
	local tree = trees .. "/" .. name
	git(repo, "worktree", "add", "-q", "-b", "work/" .. name, tree, "main")
	write(tree .. "/" .. name, name .. "\n")
	git(tree, "add", ".")
	git(tree, "commit", "-qm", name)
end
function Host.commands(run: index<Peers.Commands, "run">): Peers.Commands
	return {
		run = run,
		releaseRunning = function()
			return false
		end,
		waitForPoll = function() end,
	}
end
function Host.quiet(): Peers.Source
	return {
		processes = function()
			return {}
		end,
		pause = function()
			return nil
		end,
	}
end
function Host.landing(home: string, lock: string, repo: string, trees: string, fixedTree: string?): Landing.Policy
	return {
		config = function(_, name)
			return {
				repo = repo,
				worktree = fixedTree or trees .. "/" .. name,
				branch = if fixedTree then "work/lane" else "work/" .. name,
				main = "main",
				remote = "origin",
				setup = { "true" },
				check = { "true" },
				release = { "git", "merge", "--ff-only" },
			}
		end,
		lock = function()
			return home .. "/" .. lock
		end,
		queue = function()
			return home .. "/queue"
		end,
		commands = function()
			error("unexpected host")
		end,
		peers = function()
			error("unexpected peers")
		end,
	}
end
return Host
