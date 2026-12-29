--!strict
local Double = require("./test-double")
local fs = require("@std/fs")
local process = require("@std/process")
local LandQueue = require("./lib/land-queue")
local LaneProcess = require("./lib/lane-process")
local Lanes = require("./test-lanes")
local Queue = require("./lib/lane-operations")
local spec = require("./spec")
type Fake = { parent: number, command: string, cpu: string, stopped: boolean, identity: string }
type World = {
	root: string,
	trees: string,
	processes: { [number]: Fake },
	signals: { string },
	printed: { string },
	policy: Queue.Policy,
	deps: Queue.Deps,
	load: { average: number, cores: number },
	clock: { now: number },
	lane: Lanes.Lane,
	tick: () -> (),
	spawn: (pid: number, parent: number, command: string) -> (),
	record: (name: string, pid: string, ending: string) -> (),
	helper: (name: string, pid: number, children: { [number]: string }) -> (),
}
local function world(directory: string): World
	local lane = Lanes.open(directory, 9, true)
	local deps, root, trees = lane.deps, lane.root, lane.trees
	Lanes.directories(root .. "/reports", trees)
	lane.clock.now = 1000
	local processes: { [number]: Fake } = {}
	local signals: { string } = {}
	local load = { average = 20, cores = 8 }
	deps.land = Double.returns(900)
	deps.load = function()
		return load
	end
	deps.identity = function(pid: number)
		local found = processes[pid]
		return if found then found.identity else nil
	end
	deps.tree = function(pid: number)
		local entries: { LaneProcess.Entry } = {}
		local function add(id: number)
			local found = processes[id]
			if not found then
				return
			end
			table.insert(entries, {
				pid = id,
				parent = found.parent,
				stopped = found.stopped,
				cpu = found.cpu,
				command = found.command,
			})
			for child = id + 1, id + 9 do
				if processes[child] and processes[child].parent == id then
					add(child)
				end
			end
		end
		add(pid)
		return entries
	end
	deps.signal = function(pid: number, signal: string)
		local found = processes[pid]
		table.insert(signals, signal .. " " .. pid)
		if not found then
			return false
		end
		if signal == "STOP" or signal == "CONT" then
			found.stopped = signal == "STOP"
		elseif signal == "KILL" then
			processes[pid] = nil
		end
		return true
	end
	deps.secondary = Lanes.harness("extra")
	local function spawn(pid: number, parent: number, command: string)
		processes[pid] =
			{ parent = parent, command = command, cpu = "0:01", stopped = false, identity = "start " .. pid }
	end
	local function record(name: string, pid: string, ending: string)
		local before = if lane.has("runs.tsv") then lane.read("runs.tsv") else ""
		lane.put("runs.tsv", before .. ("%s\tno\t600\t900\t%s\tstart %s\t%s\n"):format(name, pid, pid, ending))
	end
	return {
		root = root,
		trees = trees,
		processes = processes,
		signals = signals,
		printed = lane.printed,
		policy = lane.policy,
		deps = deps,
		load = load,
		clock = lane.clock,
		lane = lane,
		tick = lane.tick,
		spawn = spawn,
		record = record,
		helper = function(name, pid, children)
			spawn(pid, 1, "helper")
			for child, command in children do
				spawn(child, pid, command)
			end
			fs.createDirectory(trees .. "/" .. name)
			record(name, tostring(pid), "running\textra")
		end,
	}
end
return spec(function(_, expect, describe, inDirectory)
	local function stopped(at: World): { number }
		local found: { number } = {}
		for pid, entry in at.processes do
			if entry.stopped then
				table.insert(found, pid)
			end
		end
		table.sort(found)
		return found
	end
	local function landing(at: World)
		at.spawn(900, 1, "landing")
		LandQueue.enqueue(at.root .. "/land-queue", "ready")
		at.tick()
		assert(LandQueue.inspect(at.root .. "/land-queue", at.deps.identity).alive)
	end
	describe("helpers during a landing", function()
		inDirectory(
			"stops the newest helpers with their children, spares a named check and resumes them",
			"landing-pause",
			function(directory)
				local at = world(directory)
				at.helper("a", 10, { [11] = "tool" })
				at.helper("b", 20, { [21] = "tool", [22] = "lute run check" })
				at.helper("c", 30, {})
				at.spawn(23, 22, "worker")
				landing(at)
				expect(stopped(at)):toEqual({})
				at.policy.landingPause = { keep = 1, spare = { "run check" } }
				at.load.average = 8
				at.tick()
				expect(stopped(at)):toEqual({})
				at.load.average = 9
				at.tick()
				expect(stopped(at)):toEqual({ 20, 21, 30 })
				expect(at.printed):toContain("PAUSED b: landing running, load 9.00 on 8 cores; 2 processes stopped")
				local before = #at.signals
				at.tick()
				expect(#at.signals):toBe(before)
				at.lane.run("status")
				expect(at.printed):toContain("b\tpaused for a landing\t2 stopped")
				at.lane.put("reports/c.txt", "ready")
				at.tick()
				expect(stopped(at)):toEqual({ 20, 21 })
				at.load.average = 2
				at.tick()
				expect(stopped(at)):toEqual({})
				expect(at.printed):toContain("RESUMED b: load 2.00 on 8 cores")
				expect(at.lane.has("landing-pauses")):toBe(false)
			end
		)
		inDirectory(
			"resumes helpers after a crash, a removed policy or a failed tick, never a reused process",
			"landing-pause-crash",
			function(directory)
				local at = world(directory)
				at.helper("a", 10, { [11] = "tool", [12] = "tool" })
				landing(at)
				at.policy.landingPause = { keep = 0 }
				local signal = assert(at.deps.signal)
				at.deps.signal = function(pid, name)
					if pid == 11 then
						expect(at.lane.read("landing-pauses")):toContain("a\t10\tstart 10\na\t11\t")
						error("killed here")
					end
					return signal(pid, name)
				end
				expect(pcall(at.tick)):toBe(false)
				expect(stopped(at)):toEqual({ 10 })
				at.deps.signal = signal
				at.processes[12].identity = "another process"
				at.processes[900] = nil
				at.deps.hygiene = function(): ()
					error("hygiene broke")
				end
				local ok, problem = pcall(at.tick)
				expect(ok):toBe(false)
				expect(tostring(problem)):toContain("hygiene broke")
				expect(stopped(at)):toEqual({})
				expect(at.signals):toEqual({ "STOP 10", "CONT 11", "CONT 10" })
				at.deps.hygiene = function() end
				landing(at)
				expect(stopped(at)):toEqual({ 10, 11, 12 })
				at.policy.landingPause = nil
				at.deps.signal = function(pid, name)
					return pid ~= 11 and signal(pid, name)
				end
				at.tick()
				expect(stopped(at)):toEqual({ 11 })
				expect(at.printed):toContain("HELD a: could not resume PID 11; the next tick retries")
				at.deps.signal = signal
				at.tick()
				expect(stopped(at)):toEqual({})
			end
		)
		inDirectory(
			"leaves its own helper and a process that something else stopped, and caps new starts while a landing runs",
			"landing-pause-shared",
			function(directory)
				local at = world(directory)
				at.helper("a", 10, { [11] = "tool" })
				landing(at)
				at.processes[11].stopped = true
				at.policy.landingPause = { keep = 0 }
				at.tick()
				at.processes[900] = nil
				at.tick()
				expect(stopped(at)):toEqual({ 11 })
				local own = assert(at.deps.tree)
				at.deps.tree = function(pid)
					local entries = own(pid)
					table.insert(
						entries,
						{ pid = process.pid(), parent = pid, stopped = false, cpu = "0:01", command = "lanes tick" }
					)
					return entries
				end
				local before = #at.signals
				landing(at)
				expect(#at.signals):toBe(before)
				at.processes[900] = nil
				at.deps.tree = own
				at.tick()
				at.load.average = 1
				at.policy.landingPause = { keep = 1 }
				at.lane.brief("b")
				landing(at)
				expect(at.printed):toContain("HELD b: total helper cap (1) reached while a landing runs")
				at.policy.landingPause = { keep = 0.5 }
				expect(pcall(at.tick)):toBe(false)
			end
		)
		inDirectory(
			"stops and resumes a real helper tree through the standard host",
			"landing-pause-host",
			function(directory)
				local started = process.run({
					"/bin/sh",
					"-c",
					[[nohup sh -c 'sleep 47 & wait' >/dev/null 2>&1 & echo $!]],
				})
				local pid = LaneProcess.parsePid((started.stdout:gsub("%s", "")))
				local ok, problem = pcall(function()
					local at = world(directory)
					local host = Queue.host({
						primary = at.deps.primary,
						peers = { helpers = {}, resources = {} },
						executable = at.deps.executable,
						landCommand = { "true" },
					})
					while #LaneProcess.processes(pid) < 2 do
						process.run({ "sleep", "0.05" })
					end
					at.deps.identity = function(id)
						return if id == 900 then "landing" else host.identity(id)
					end
					at.deps.tree, at.deps.signal = host.tree, host.signal
					at.policy.landingPause = { keep = 0 }
					at.lane.put(
						"runs.tsv",
						("a\tno\t600\t900\t%d\t%s\trunning\textra\n"):format(pid, assert(host.identity(pid)))
					)
					fs.createDirectory(at.trees .. "/a")
					LandQueue.enqueue(at.root .. "/land-queue", "ready")
					at.tick()
					for _, entry in LaneProcess.processes(pid) do
						expect(entry.stopped):toBe(true)
					end
					at.load.average = 0
					at.tick()
					for _, entry in LaneProcess.processes(pid) do
						expect(entry.stopped):toBe(false)
					end
				end)
				LaneProcess.killTree(pid)
				assert(ok, tostring(problem))
			end
		)
	end)
	describe("reported helpers", function()
		local function report(at: World)
			at.helper("a", 10, { [11] = "tool server" })
			at.lane.put("reports/a.txt", "ready")
			at.policy.reportedIdleSeconds = 300
			at.deps.wait = function() end
		end
		inDirectory(
			"waits until no process of the tree used CPU, then ends the whole tree",
			"idle-tree",
			function(directory)
				local at = world(directory)
				report(at)
				at.tick()
				at.clock.now += 299
				at.processes[11].cpu = "0:02"
				at.tick()
				at.clock.now += 299
				at.tick()
				expect(at.signals):toEqual({})
				at.clock.now += 1
				at.tick()
				expect(at.signals):toEqual({ "TERM 10", "KILL 10", "KILL 11" })
				expect(at.printed):toContain(
					"ENDING a: reported helper PID 10 and its 1 child processes used no CPU for 300s"
				)
			end
		)
		inDirectory(
			"never ends a helper with another child, or a process that took a child's PID",
			"idle-children",
			function(directory)
				local at = world(directory)
				report(at)
				at.policy.reportedIdleChildren = { "^tool server$" }
				at.spawn(12, 10, "release")
				at.tick()
				at.clock.now += 600
				at.tick()
				expect(at.signals):toEqual({})
				at.processes[12] = nil
				at.tick()
				at.clock.now += 300
				at.deps.wait = function()
					at.processes[11].identity = "another process"
				end
				at.tick()
				expect(at.signals):toEqual({ "TERM 10", "KILL 10" })
			end
		)
	end)
	describe("stale continuations", function()
		local function pending(at: World): { string }
			local names: { string } = {}
			for name in at.lane.read("runs.tsv"):gmatch("([^\t\n]+)\t[^\n]+\tcontinue\n") do
				table.insert(names, name)
			end
			return names
		end
		inDirectory(
			"prunes a landed or relaned lane without a worktree and keeps every other request",
			"prune-continuations",
			function(directory)
				local at = world(directory)
				for _, name in { "1-landed", "2-relaned", "3-present", "4-lost", "5-queued", "6-live" } do
					at.record(name, if name == "6-live" then "60" else "-", "reported\textra\tcontinue")
				end
				at.spawn(60, 1, "helper")
				fs.createDirectory(at.trees .. "/3-present")
				at.lane.put(
					"land-queue/results",
					"1\tLANDED 1-landed abc\n2\tLANDED 2rr-relaned abc\n3\tLANDED 3-present abc\n4\tLANDED 6-live abc\n"
				)
				at.lane.brief("5-queued")
				at.tick()
				expect(#pending(at)):toBe(6)
				at.policy.pruneContinuations = "landed"
				at.tick()
				expect(pending(at)):toEqual({ "3-present", "4-lost", "5-queued", "6-live" })
				expect(at.printed):toContain("PRUNED 1-landed continuation: it has no worktree and it landed")
				expect(at.printed):toContain("PRUNED 2-relaned continuation: it has no worktree and 2rr-relaned landed")
				at.policy.pruneContinuations = "missing"
				fs.move(at.trees, directory .. "/away")
				at.tick()
				expect(#pending(at)):toBe(4)
				fs.move(directory .. "/away", at.trees)
				at.tick()
				expect(pending(at)):toEqual({ "3-present", "5-queued", "6-live" })
			end
		)
	end)
end)
