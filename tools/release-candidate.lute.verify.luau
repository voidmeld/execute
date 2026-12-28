--!strict
local Double = require("./test-double")

local Candidate = require("./lib/release-candidate")
local Files = require("./lib/ops-files")
local Retention = require("./lib/ops-retention")
local Transaction = require("../extensions/roblox/place-transaction")
local spec = require("./spec")
local fs = require("@std/fs")
local process = require("@std/process")

local function digest(path: string): string?
	local bytes = Files.readFile(path)
	return if bytes then Files.sha256(bytes) else nil
end

return spec(function(_, expect, _, inDirectory)
	inDirectory(
		"binds a real checkout to its commit, tracked files and prepared files",
		"release-candidate",
		function(root)
			local function git(...: string)
				local result = process.run({
					"git",
					"-C",
					root,
					"-c",
					"user.name=Test",
					"-c",
					"user.email=test@example.com",
					"-c",
					"core.hooksPath=/dev/null",
					...,
				})
				assert(result.ok, result.stderr)
			end
			git("init", "--quiet", "--initial-branch=main")
			fs.writeStringToFile(root .. "/.gitignore", "build\n")
			fs.writeStringToFile(root .. "/source", "one")
			git("add", ".")
			git("commit", "--quiet", "-m", "one")
			fs.createDirectory(root .. "/build")
			fs.writeStringToFile(root .. "/build/place", "bytes")
			local reader = Candidate.reader(root, process.run, digest)
			local candidate = assert(Candidate.freeze(reader, { "build/place" }))
			expect(#candidate.commit):toBe(40)
			expect(candidate.files):toEqual({ ["build/place"] = Files.sha256("bytes") })
			expect(Candidate.problem(candidate, reader)):toBeNil()

			fs.writeStringToFile(root .. "/build/place", "other")
			expect(Candidate.problem(candidate, reader)):toBe("candidate_file_changed:build/place")
			fs.remove(root .. "/build/place")
			expect(Candidate.problem(candidate, reader)):toBe("candidate_file_missing:build/place")
			local _, missing = Candidate.freeze(reader, { "build/place" })
			expect(missing):toBe("candidate_file_missing:build/place")
			fs.writeStringToFile(root .. "/build/place", "bytes")

			fs.writeStringToFile(root .. "/extra", "untracked")
			expect(Candidate.problem(candidate, reader)):toBe("candidate_checkout_dirty")
			local _, dirty = Candidate.freeze(reader, {})
			expect(dirty):toBe("candidate_checkout_dirty")
			git("add", ".")
			git("commit", "--quiet", "-m", "two")
			expect(Candidate.problem(candidate, reader) or ""):toContain("candidate_commit_changed:")

			candidate = assert(Candidate.freeze(reader, {}))
			for _, mark in { "assume-unchanged", "skip-worktree" } do
				git("update-index", "--" .. mark, "source")
				fs.writeStringToFile(root .. "/source", "edited")
				expect(Candidate.problem(candidate, reader)):toBe("candidate_checkout_dirty")
				fs.writeStringToFile(root .. "/source", "one")
				git("update-index", "--no-" .. mark, "source")
				expect(Candidate.problem(candidate, reader)):toBeNil()
			end

			local gone = Candidate.reader(root .. "/absent", process.run, digest)
			expect(Candidate.problem(candidate, gone)):toBe("candidate_checkout_unreadable")
		end
	)

	inDirectory(
		"retires old payloads of a place transaction and keeps the current one",
		"transaction-retention",
		function(root)
			fs.createDirectory(root .. "/journal")
			local version = 0
			local transaction = Transaction.new(
				{ name = "release", directory = "journal", uploadSeconds = 1, settleSeconds = 0 },
				{
					read = function(path)
						return Files.readFile(root .. "/" .. path)
					end,
					write = function(path, bytes)
						Files.writeFile(root .. "/" .. path, bytes)
					end,
				},
				Files.sha256,
				function(): (number?, string?)
					return version, nil
				end
			)
			local host: Transaction.Host = {
				key = Double.returns("key"),
				now = function()
					return os.time()
				end,
				lock = function(work)
					return work()
				end,
				place = {
					readPlace = function(): unknown
						return { path = "universes/1/places/2", root = true }
					end,
					publish = function(): (string, unknown, unknown)
						version += 1
						return tostring(version), {}, { status = 200, versionNumber = version }
					end,
					preflightRefusal = Double.returns(nil),
					validDestination = Double.returns(true),
					describeFailure = tostring,
				},
			}
			for index = 1, 4 do
				local id = "r" .. index
				assert(transaction.prepare({
					id = id,
					commit = id,
					places = { { name = "lobby", universeId = "1", placeId = "2", root = true, artifact = id } },
				}) == nil)
				assert(transaction.run(id, host).ok)
			end
			local known: Retention.Set = { r1 = true, r2 = true, r3 = true, r4 = true }
			local policy: Retention.Policy<string> = {
				keep = 2,
				history = "journal/history",
				valid = function(id)
					return id:match("^r%d$") ~= nil
				end,
				legacy = function()
					return known
				end,
				pinned = function()
					return {}
				end,
				directories = { "journal" },
				identify = Transaction.identify,
				targets = { transaction.retention("lobby") },
			}
			expect(Retention.run(root, policy, true).files):toBe(6)
			Retention.run(root, policy, false)
			local function retained(): { string }
				local found: { string } = {}
				for id in known do
					expect(transaction.state(id).status):toBe("complete")
					if fs.exists(root .. "/journal/release@lobby." .. id .. ".rbxl") then
						table.insert(found, id)
					end
				end
				table.sort(found)
				return found
			end
			expect(retained()):toEqual({ "r3", "r4" })
			policy.keep = 1
			local pointer = root .. "/journal/transaction@release.json"
			fs.writeStringToFile(pointer, (fs.readFileToString(pointer):gsub("r4", "r3")))
			Retention.run(root, policy, false)
			expect(retained()):toEqual({ "r3", "r4" })
			fs.writeStringToFile(pointer, (fs.readFileToString(pointer):gsub("r3", "r4")))
			Retention.run(root, policy, false)
			expect(retained()):toEqual({ "r4" })
		end
	)
end)
