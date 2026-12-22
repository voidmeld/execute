--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Bdd = require("@verify/src/bdd")
local LandQueue = require("./lib/land-queue")
local LaneProcess = require("./lib/lane-process")
local Queue = require("./lib/lane-operations")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")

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
	tick: () -> (),
	helper: (name: string, pid: number, children: { [number]: string }) -> (),
}

local function world(directory: string): World
	local root, trees = directory .. "/ops", directory .. "/trees"
	fs.createDirectory(root .. "/queue", { makeParents = true })
	fs.createDirectory(root .. "/reports", { makeParents = true })
	fs.createDirectory(trees)
	local processes: { [number]: Fake } = {}
	local signals: { string } = {}
	local printed: { string } = {}
	local load = { average = 20, cores = 8 }
	local clock = { now = 1000 }
	local policy: Queue.Policy = {
		stateDir = "ops",
		startInterval = 0,
		resource = "editor",
		slots = function()
			return 9
		end,
		caps = { minimum = 60, maximum = 3600 },
		main = "trunk",
		branchPrefix = "work/",
	}
	local deps: Queue.Deps = {
		land = function()
			return 900
		end,
		now = function()
			return clock.now
		end,
		hygiene = function() end,
		load = function()
			return load
		end,
		identity = function(pid)
			local found = processes[pid]
			return if found then found.identity else nil
		end,
		tree = function(pid)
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
		end,
		signal = function(pid, signal)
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
		end,
		helpers = function()
			return {}
		end,
		primary = {
			engine = "native",
			models = { heavy = "large", medium = "mid", light = "small" },
			native = true,
		},
		secondary = {
			engine = "extra",
			models = { heavy = "large", medium = "mid", light = "small" },
			reportOnStdout = false,
			args = function()
				return {}
			end,
			exhaustedUntil = function()
				return nil
			end,
		},
		executable = function(name)
			return name
		end,
		print = function(line)
			table.insert(printed, line)
		end,
		run = function()
			error("unexpected command")
		end,
	}
	return {
		root = root,
		trees = trees,
		processes = processes,
		signals = signals,
		printed = printed,
		policy = policy,
		deps = deps,
		load = load,
		clock = clock,
		tick = function()
			Queue.run(policy, "tick", directory, trees, deps)
		end,
		helper = function(name, pid, children)
			processes[pid] =
				{ parent = 1, command = "helper", cpu = "0:01", stopped = false, identity = "start " .. pid }
			for child, command in children do
				processes[child] = {
					parent = pid,
					command = command,
					cpu = "0:01",
					stopped = false,
					identity = "start " .. child,
				}
			end
			fs.createDirectory(trees .. "/" .. name)
			local file = root .. "/runs.tsv"
			local before = if fs.exists(file) then fs.readFileToString(file) else ""
			fs.writeStringToFile(
				file,
				before .. ("%s\tno\t600\t900\t%d\tstart %d\trunning\textra\n"):format(name, pid, pid)
			)
		end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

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
		at.processes[900] = { parent = 1, command = "landing", cpu = "0:01", stopped = false, identity = "start 900" }
		LandQueue.enqueue(at.root .. "/land-queue", "ready")
		at.tick()
		assert(LandQueue.inspect(at.root .. "/land-queue", at.deps.identity).alive)
	end

	test.describe("helpers during a landing", function()
		test.it("stops the newest helpers with their children, spares a named check and resumes them", function()
			Temporary.run(Temporary.root(), "landing-pause", function(directory)
				local at = world(directory)
				at.helper("a", 10, { [11] = "tool" })
				at.helper("b", 20, { [21] = "tool", [22] = "lute run check" })
				at.helper("c", 30, {})
				at.processes[23] = {
					parent = 22,
					command = "worker",
					cpu = "0:01",
					stopped = false,
					identity = "start 23",
				}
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
				Queue.run(at.policy, "status", directory, at.trees, at.deps)
				expect(at.printed):toContain("b\tpaused for a landing\t2 stopped")
				fs.writeStringToFile(at.root .. "/reports/c.txt", "ready")
				at.tick()
				expect(stopped(at)):toEqual({ 20, 21 })
				at.load.average = 2
				at.tick()
				expect(stopped(at)):toEqual({})
				expect(at.printed):toContain("RESUMED b: load 2.00 on 8 cores")
				expect(fs.exists(at.root .. "/landing-pauses")):toBe(false)
				return true
			end)
		end)

		test.it("resumes helpers after a crash, a removed policy or a failed tick, never a reused process", function()
			Temporary.run(Temporary.root(), "landing-pause-crash", function(directory)
				local at = world(directory)
				at.helper("a", 10, { [11] = "tool", [12] = "tool" })
				landing(at)
				at.policy.landingPause = { keep = 0 }
				local signal = assert(at.deps.signal)
				at.deps.signal = function(pid, name)
					if pid == 11 then
						expect(fs.readFileToString(at.root .. "/landing-pauses")):toContain("a\t10\tstart 10\na\t11\t")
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
				return true
			end)
		end)

		test.it(
			"leaves its own helper and a process that something else stopped, and caps new starts while a landing runs",
			function()
				Temporary.run(Temporary.root(), "landing-pause-shared", function(directory)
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
						table.insert(entries, {
							pid = process.pid(),
							parent = pid,
							stopped = false,
							cpu = "0:01",
							command = "lanes tick",
						})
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
					fs.writeStringToFile(at.root .. "/queue/b.txt", "editor: no\ncap: 10m\nmodel: heavy\nWork.\n")
					landing(at)
					expect(at.printed):toContain("HELD b: total helper cap (1) reached while a landing runs")
					at.policy.landingPause = { keep = 0.5 }
					expect(pcall(at.tick)):toBe(false)
					return true
				end)
			end
		)

		test.it("stops and resumes a real helper tree through the standard host", function()
			Temporary.run(Temporary.root(), "landing-pause-host", function(directory)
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
					fs.writeStringToFile(
						at.root .. "/runs.tsv",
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
				return true
			end)
		end)
	end)

	test.describe("reported helpers", function()
		local function report(at: World)
			at.helper("a", 10, { [11] = "tool server" })
			fs.writeStringToFile(at.root .. "/reports/a.txt", "ready")
			at.policy.reportedIdleSeconds = 300
			at.deps.wait = function() end
		end

		test.it("waits until no process of the tree used CPU, then ends the whole tree", function()
			Temporary.run(Temporary.root(), "idle-tree", function(directory)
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
				return true
			end)
		end)

		test.it("never ends a helper with another child, or a process that took a child's PID", function()
			Temporary.run(Temporary.root(), "idle-children", function(directory)
				local at = world(directory)
				report(at)
				at.policy.reportedIdleChildren = { "^tool server$" }
				at.processes[12] =
					{ parent = 10, command = "release", cpu = "0:01", stopped = false, identity = "start 12" }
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
				return true
			end)
		end)
	end)

	test.describe("stale continuations", function()
		local function continuation(at: World, name: string, pid: string)
			local file = at.root .. "/runs.tsv"
			local before = if fs.exists(file) then fs.readFileToString(file) else ""
			fs.writeStringToFile(
				file,
				before .. ("%s\tno\t600\t900\t%s\tstart %s\treported\textra\tcontinue\n"):format(name, pid, pid)
			)
		end
		local function pending(at: World): { string }
			local names: { string } = {}
			for name in fs.readFileToString(at.root .. "/runs.tsv"):gmatch("([^\t\n]+)\t[^\n]+\tcontinue\n") do
				table.insert(names, name)
			end
			return names
		end

		test.it("prunes a landed or relaned lane without a worktree and keeps every other request", function()
			Temporary.run(Temporary.root(), "prune-continuations", function(directory)
				local at = world(directory)
				for _, name in { "1-landed", "2-relaned", "3-present", "4-lost", "5-queued", "6-live" } do
					continuation(at, name, if name == "6-live" then "60" else "-")
				end
				at.processes[60] =
					{ parent = 1, command = "helper", cpu = "0:01", stopped = false, identity = "start 60" }
				fs.createDirectory(at.trees .. "/3-present")
				fs.createDirectory(at.root .. "/land-queue")
				fs.writeStringToFile(
					at.root .. "/land-queue/results",
					"1\tLANDED 1-landed abc\n2\tLANDED 2rr-relaned abc\n3\tLANDED 3-present abc\n4\tLANDED 6-live abc\n"
				)
				fs.writeStringToFile(at.root .. "/queue/5-queued.txt", "editor: no\ncap: 10m\nmodel: heavy\nWork.\n")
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
				return true
			end)
		end)
	end)
end
