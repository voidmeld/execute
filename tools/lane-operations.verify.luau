--!strict
local fs = require("@std/fs")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Queue = require("./lib/lane-operations")
local LandQueue = require("./lib/land-queue")
local process = require("@std/process")
local quota = require("./lib/lane-quota")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("configured lane operations", function()
		test.it("starts the configured landing after its durable owner is recorded", function()
			Temporary.run(Temporary.root(), "landing-host", function(dir)
				local worker: Queue.Harness = {
					engine = "native",
					model = "default",
					reportOnStdout = true,
					args = function()
						return {}
					end,
					exhaustedUntil = function()
						return nil
					end,
				}
				local host = Queue.host({
					primary = worker,
					peers = { helpers = {}, resources = {} },
					executable = function()
						return nil
					end,
					landCommand = {
						"/bin/sh",
						"-c",
						[[test "$1" = -- && test "$3" = 'ready $ (now)' && printf 'LANDED %s abc123\n' "$2" && echo done >complete]],
						"fixture",
					},
				})
				LandQueue.enqueue(dir, "ready", "ready $ (now)")
				local message = ""
				assert(process.run({ "mkfifo", dir .. "/complete" }).ok)
				local function report(line: string)
					message = line
				end
				LandQueue.drain(dir, dir, host.land, report, host.identity)
				local completed = process.run({ "cat", dir .. "/complete" }, { timeout = 15 })
				test.expect(completed.stdout):toBe("done\n")
				LandQueue.drain(dir, dir, host.land, report, function()
					return nil
				end)
				test.expect(message):toContain("LANDED ready abc123")
				test.expect(LandQueue.held(dir).ready):toBeFalsy()
				return true
			end)
		end)

		test.it("keeps a reset printed for the current local minute on the same day", function()
			local reset = 1795788000
			local detect = quota({ "^capacity reached" }, {}, 3600)
			local diagnostic = "capacity reached. Try again at " .. os.date("%I:%M %p", reset)
			test.expect(detect(diagnostic, reset + 29)):toBe(reset)
		end)

		test.it("resumes an exhausted worker in place and dispatches the secondary again after reset", function()
			Temporary.run(Temporary.root(), "lane-operation", function(repo)
				local root = repo .. "/ops"
				local trees = repo .. "/trees"
				fs.createDirectory(root .. "/queue", { makeParents = true })
				local live: { [number]: string } = {}
				local now, pid = 1000, 10
				local starts: { string } = {}
				local function harness(engine: string): Queue.Harness
					return {
						engine = engine,
						model = engine .. "-model",
						reportOnStdout = false,
						args = function(_, _, model)
							return { "--model", model }
						end,
						exhaustedUntil = quota({ "limit reached" }, {}, 60),
					}
				end
				local deps: Queue.Deps = {
					land = function()
						error("unexpected landing")
					end,
					now = function()
						return now
					end,
					hygiene = function() end,
					identity = function(id)
						return live[id]
					end,
					helpers = function()
						return {}
					end,
					primary = harness("native"),
					secondary = harness("extra"),
					executable = function(name)
						return name
					end,
					print = function() end,
					run = function(argv, cwd)
						if argv[1] == "git" then
							fs.createDirectory(argv[#argv - 1], { makeParents = true })
							return ""
						end
						table.insert(starts, assert(cwd:match("([^/]+)$")) .. "/" .. argv[#argv])
						pid += 1
						live[pid] = tostring(pid)
						return tostring(pid)
					end,
				}
				local policy: Queue.Policy = {
					stateDir = "ops",
					resource = "editor",
					slots = function()
						return 1
					end,
					caps = { short = 60 },
					main = "trunk",
					branchPrefix = "work/",
				}
				local function tick()
					Queue.run(policy, "tick", repo, trees, deps)
				end
				local function brief(name: string, heavy: string)
					fs.writeStringToFile(
						root .. "/queue/" .. name .. ".txt",
						"editor: " .. heavy .. "\ncap: short\nWork.\n"
					)
				end
				brief("a", "yes")
				brief("b", "yes")
				brief("c", "no")
				tick()
				test.expect(starts):toEqual({ "a/extra-model", "c/extra-model" })
				live[11] = nil
				fs.writeStringToFile(root .. "/reports/a.log", "limit reached\nretry-after: 30")
				now += 10
				brief("d", "no")
				tick()
				test.expect(starts):toEqual({ "a/extra-model", "c/extra-model", "a/native-model", "d/native-model" })
				test.expect(fs.readFileToString(root .. "/reports/a.resume")):toContain("original lane cap")
				test.expect(fs.readFileToString(root .. "/extra-exhausted-until")):toBe("1040\n")
				now = 1061
				brief("e", "no")
				tick()
				test.expect(starts[5]):toBe("e/extra-model")
				test.expect(fs.readFileToString(root .. "/runs.tsv")):toContain("\tover the cap\tnative")
				deps.executable = function(name)
					return if name == "native" then name else nil
				end
				brief("f", "no")
				tick()
				test.expect(starts[6]):toBe("f/native-model")
				deps.secondary = nil
				brief("g", "no")
				tick()
				test.expect(starts[7]):toBe("g/native-model")
				return true
			end)
		end)
	end)
end
