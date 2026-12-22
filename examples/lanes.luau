--!strict

local Lanes = require("../tools/lib/lane-operations")
local fs = require("@std/fs")
local process = require("@std/process")

local repo = ".lute/tmp/lanes-example-" .. tostring(process.pid())
local trees = repo .. "/trees"
local queue = repo .. "/.ops/lanes/queue"
local clock = 1000
local running = true

local policy: Lanes.Policy = {
	stateDir = ".ops/lanes",
	resource = "workbench",
	slots = function()
		return 1
	end,
	lightSlots = function()
		return 2
	end,
	caps = { minimum = 60, maximum = 3600 },
	main = "main",
	branchPrefix = "lane/",
}

local deps: Lanes.Deps = {
	primary = { engine = "native", models = { heavy = "large", medium = "mid", light = "small" }, native = true },
	secondary = {
		engine = "worker",
		command = "./start-worker",
		models = { heavy = "large", medium = "mid", light = "small" },
		args = function(tree: string, report: string, model: string): { string }
			return { tree, report, model }
		end,
		reportOnStdout = false,
		exhaustedUntil = function(): number?
			return nil
		end,
	},
	executable = function(name: string): string?
		return name
	end,
	run = function(command: { string }): string
		print("run", table.concat(command, " ", 1, math.min(#command, 3)))
		return if command[1] == "/bin/sh" then "4242\n" else ""
	end,
	identity = function(): string?
		return if running then "started once" else nil
	end,
	now = function(): number
		return clock
	end,
	helpers = function(): { [string]: boolean }
		return {}
	end,
	hygiene = function() end,
	land = function(): string
		error("nothing is queued for landing")
	end,
	print = print,
}

fs.createDirectory(queue, { makeParents = true })
for _, name in { "docs", "api" } do
	fs.writeStringToFile(
		queue .. "/" .. name .. ".txt",
		"workbench: no\ncap: 10m\nmodel: light\nImprove " .. name .. ".\n"
	)
	Lanes.run(policy, "admit", repo, trees, deps, queue .. "/" .. name .. ".txt")
end

Lanes.run(policy, "tick", repo, trees, deps)
clock += 601
running = false
fs.writeStringToFile(repo .. "/.ops/lanes/reports/api.txt", "Verdict: ready\n")
Lanes.run(policy, "status", repo, trees, deps)
print("docs", Lanes.classify({ startedAt = 1000, reported = false, alive = true }, clock, 600))

fs.removeDirectory(repo, { recursive = true })
