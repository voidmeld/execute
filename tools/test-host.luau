--!strict
local Command = require("./lib/command-result")
local process = require("@std/process")
local Landing = require("./lib/landing")
local Peers = require("./lib/lane-peers")

local Host = {}
type Git = (string, ...string) -> string

function Host.git(run: typeof(process.run), unsigned: boolean?): Git
	return function(cwd: string, ...: string): string
		local args = if unsigned then { "git", "-c", "commit.gpgSign=false", ... } else { "git", ... }
		local result = run(args, { cwd = cwd })
		assert(Command.passed(result), result.stderr)
		return (result.stdout:gsub("%s+$", ""))
	end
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
