--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local Command = require("./lib/command-result")
local Twin = require("./lib/twin-checkout")

local A, B, C, D = string.rep("a", 40), string.rep("b", 40), string.rep("c", 40), string.rep("d", 40)

local function real(inUse: () -> string): Twin.Host
	return {
		run = function(command, cwd)
			return process.run(command, { cwd = cwd })
		end,
		exists = fs.exists,
		list = function(directory)
			local entries: { Twin.Entry } = {}
			for _, entry in fs.listDirectory(directory) do
				local modified = fs.metadata(directory .. "/" .. entry.name).modified:toSeconds()
				table.insert(entries, { name = entry.name, directory = entry.type == "dir", modified = modified })
			end
			return entries
		end,
		createDirectory = function(path)
			fs.createDirectory(path, { makeParents = true })
		end,
		move = function(from, to)
			fs.move(from, to)
		end,
		remove = function(path)
			fs.removeDirectory(path, { recursive = true })
		end,
		inUse = inUse,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("twin checkout", function()
		it("keeps recent, marked and in-use snapshots and orders ties by name", function()
			local held = Twin.held("serve /builds/" .. A .. "/game.json\nabc " .. string.rep("e", 41))
			expect(held):toEqual({ [A] = true })
			local snapshots = {
				{ name = A, modified = 1 },
				{ name = B, modified = 2 },
				{ name = C, modified = 2 },
				{ name = D, modified = 3 },
				{ name = "checkout", modified = 0 },
			}
			expect(Twin.stale(snapshots, held, 1)):toEqual({ B, C })
			expect(Twin.stale(snapshots, held, 3)):toEqual({})
		end)

		it("prunes only stale snapshots and finishes an interrupted removal", function()
			Temporary.run(Temporary.root(), "twin-prune", function(root)
				for _, name in { A, B, C, D, "checkout", "discarded-" .. A, "discarded-notes" } do
					fs.createDirectory(root .. "/" .. name)
				end
				fs.writeStringToFile(root .. "/" .. C .. "/.held", "")
				local host = real(function()
					return "open " .. root .. "/" .. B .. "/file"
				end)
				local keep: Twin.Keep = { builds = root, active = A, recent = 0, marker = ".held" }
				expect(Twin.prune(host, keep)):toEqual({ D })
				local names: { string } = {}
				for _, entry in fs.listDirectory(root) do
					table.insert(names, entry.name)
				end
				table.sort(names)
				expect(names):toEqual({ A, B, C, "checkout", "discarded-notes" })
				keep.active = D
				expect(Twin.prune(host, keep)):toEqual({})
				return true
			end)
		end)

		it("prepares an immutable snapshot of a real commit once", function()
			Temporary.run(Temporary.root(), "twin-stage", function(root)
				local repo = root .. "/repo"
				fs.createDirectory(repo)
				local function git(...: string): string
					local result = process.run(
						{ "git", "-c", "user.name=Spec", "-c", "user.email=spec@example.invalid", ... },
						{ cwd = repo }
					)
					assert(Command.passed(result), result.stderr)
					return (result.stdout:gsub("%s+$", ""))
				end
				git("init", "--quiet")
				fs.writeStringToFile(repo .. "/value", "one")
				git("add", "value")
				git("commit", "--quiet", "-m", "one")
				local commit = git("rev-parse", "HEAD")
				local setups = 0
				local spec: Twin.Spec = {
					repo = repo,
					builds = root .. "/builds",
					commit = commit,
					exclude = { "/private" },
					setup = function(scratch)
						setups += 1
						fs.writeStringToFile(scratch .. "/generated", "ready")
						fs.writeStringToFile(scratch .. "/private", "local")
					end,
				}
				local host = real(function()
					return ""
				end)
				local slot = Twin.stage(host, spec)
				expect(fs.readFileToString(slot .. "/value")):toBe("one")
				expect(fs.readFileToString(slot .. "/generated")):toBe("ready")
				expect(fs.exists(slot .. "/private")):toBe(false)
				expect(fs.exists(slot .. "/.git")):toBe(false)
				expect(Twin.stage(host, spec)):toBe(slot)
				expect(setups):toBe(1)
				fs.writeStringToFile(repo .. "/value", "two")
				git("commit", "--quiet", "-am", "two")
				spec.active, spec.commit = commit, git("rev-parse", "HEAD")
				expect(fs.readFileToString(Twin.stage(host, spec) .. "/value")):toBe("two")
				expect(fs.readFileToString(slot .. "/value")):toBe("one")
				return true
			end)
		end)

		it("restarts a dead server once and accepts only the stamped commit", function()
			local now, stamps, restarts = 0, 0, 0
			local readings: { Twin.Reading } = {
				{ reachable = false },
				{ reachable = false },
				{ reachable = true, generation = "1", commit = A },
				{ reachable = true, generation = "2", commit = B },
				{ reachable = true, generation = "2", commit = A },
			}
			local index = 0
			local sync: Twin.Sync = {
				commit = A,
				stamp = function()
					stamps += 1
					return tostring(stamps)
				end,
				read = function()
					index += 1
					return readings[index] or { reachable = true, generation = "old" }
				end,
				restart = function()
					restarts += 1
				end,
				wait = function()
					now += 1
				end,
				clock = function()
					return now
				end,
				seconds = 10,
			}
			expect((Twin.sync(sync))):toBe("2")
			expect(restarts):toBe(1)
			local generation, problem = Twin.sync(sync)
			expect(generation):toBe(nil)
			expect(problem):toBe("twin_not_synced:" .. A .. " generation=old expected=3")
		end)
	end)
end
