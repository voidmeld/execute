--!strict
local Command = require("./command-result")
local fs = require("@std/fs")
local process = require("@std/process")
local Peers = require("./lane-peers")
local hygiene = require("./lane-hygiene-host")
local Files = require("./ops-files")
local LaneProcess = require("./lane-process")
local Load = require("./host-load")
local task = require("@std/task")
local Rules = require("./lane-rules")
type NativeHarness = Rules.NativeHarness
type Harness = Rules.Harness
type Memory = Rules.Memory
type ResourceProcess = Rules.ResourceProcess
type Idle = Rules.Idle
type Deps = Rules.Deps
export type HostConfig = {
	primary: NativeHarness,
	secondary: Harness?,
	secondaries: { Harness }?,
	memory: (() -> Memory?)?,
	resources: (() -> { ResourceProcess })?,
	peers: Peers.Policy,
	landCommand: { string },
	idle: (() -> { Idle })?,
	executable: (string) -> string?,
	capture: (({ string }, process.ProcessRunOptions?) -> process.ProcessResult)?,
}
local function host(config: HostConfig): Deps
	local capture: ({ string }, process.ProcessRunOptions?) -> process.ProcessResult = config.capture or process.run
	return {
		load = Load.probe(capture),
		bootTime = function()
			local result = capture({ "sysctl", "-n", "kern.boottime" })
			return if Command.passed(result) then tonumber(result.stdout:match("sec = (%d+)") or "") else nil
		end,
		primary = config.primary,
		secondary = config.secondary,
		secondaries = config.secondaries,
		idle = config.idle,
		executable = config.executable,
		memory = config.memory,
		resources = config.resources,
		realpath = function(directory)
			local result = capture({ "realpath", directory })
			return if Command.passed(result) then (result.stdout:gsub("\n$", "")) else nil
		end,
		signal = function(pid, signal)
			return Command.passed(capture({ "kill", "-" .. signal, tostring(pid) }))
		end,
		wait = function(seconds)
			task.wait(seconds)
		end,
		created = function(path)
			local ok, metadata = pcall(fs.metadata, path)
			return if ok then math.floor(metadata.created:toSeconds()) else nil
		end,
		modified = function(path)
			local ok, metadata = pcall(fs.metadata, path)
			return if ok then math.floor(metadata.modified:toSeconds()) else nil
		end,
		behind = function(repo, revision, trunk)
			local onTrunk = capture({ "git", "merge-base", "--is-ancestor", revision, trunk }, { cwd = repo })
			if not Command.passed(onTrunk) then
				return nil
			end
			local count = capture({ "git", "rev-list", "--count", revision .. ".." .. trunk }, { cwd = repo })
			return if Command.passed(count) then tonumber((count.stdout:gsub("%s", ""))) else nil
		end,
		ahead = function(repo, branch, trunk)
			local count = capture(
				{ "git", "rev-list", "--count", trunk .. "..refs/heads/" .. branch, "--" },
				{ cwd = repo }
			)
			return if Command.passed(count) then tonumber((count.stdout:gsub("%s", ""))) else nil
		end,
		revision = function(repo, ref)
			local result = capture({ "git", "rev-parse", "--verify", "--quiet", ref .. "^{commit}" }, { cwd = repo })
			return if Command.passed(result) then result.stdout:match("^(%x+)%s*$") else nil
		end,
		stacked = function(repo, branch, trunk, prefix)
			local listed = capture(
				{ "git", "for-each-ref", "--format=%(refname)", "refs/heads/" .. prefix },
				{ cwd = repo }
			)
			local found: { string } = {}
			if not Command.passed(listed) then
				return found
			end
			local function contains(ancestor: string, descendant: string): boolean
				return Command.passed(
					capture({ "git", "merge-base", "--is-ancestor", ancestor, descendant }, { cwd = repo })
				)
			end
			local own = "refs/heads/" .. branch
			for ref in listed.stdout:gmatch("[^\n]+") do
				if ref ~= own and contains(ref, own) and not contains(ref, trunk) and not contains(own, ref) then
					table.insert(found, ref:sub(#prefix + 12))
				end
			end
			table.sort(found)
			return found
		end,
		hygiene = hygiene,
		now = function()
			return os.time()
		end,
		tree = function(pid)
			return LaneProcess.processes(pid, capture)
		end,
		identity = function(pid)
			return (Files.processState(pid))
		end,
		helpers = function(trees)
			return Peers.real(config.peers, trees .. "/").helpers()
		end,
		print = print,
		run = function(argv, cwd)
			local result = capture(argv, { cwd = cwd, timeout = 900 })
			assert(Command.passed(result), argv[1] .. ": " .. result.stderr)
			return result.stdout
		end,
		land = function(repo, entries, output)
			local argv = {
				"/bin/sh",
				"-c",
				'log=$1; shift; nohup "$@" </dev/null >"$log" 2>&1 & echo $!',
				"landing",
				output,
				"/bin/sh",
				"-c",
				[[
base=${1%.log}; shift
while test -f "$base.running"; do
	if test -f "$base.pid" && read -r owner <"$base.pid" && test "$owner" = "$$"; then
		exec "$@"
	fi
	sleep 0.1
done
]],
				"landing",
				output,
			}
			table.move(config.landCommand, 1, #config.landCommand, #argv + 1, argv)
			table.insert(argv, "--")
			for _, entry in entries do
				table.insert(argv, entry.name)
				table.insert(argv, entry.reason or "")
			end
			local result = capture(argv, { cwd = repo })
			assert(Command.passed(result), result.stderr)
			return LaneProcess.parsePid(result.stdout:match("^%s*(%d+)%s*$") or "")
		end,
	}
end
return host
