--!strict

local fs = require("@std/fs")
local process = require("@std/process")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local TemporaryDirectory = require("@verify/src/checks").temporaryDirectory
local GitBatch = require("./git-batch")
local CommandResult = require("../../tools/lib/command-result")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	test.it("matches Git filters and unusual file names and fails atomically on missing files", function()
		TemporaryDirectory.run(TemporaryDirectory.root(), "execute-hash", function(root)
			local init = process.run({ "git", "init", "-q", root })
			assert(CommandResult.passed(init), init.stderr)
			fs.writeStringToFile(root .. "/.gitattributes", "*.txt text\n")
			local names =
				{ "-leading", '"quote', "back\\slash", "line\nbreak", "tab\there", "a b", "cr\r", "filtered.txt" }
			for i, name in names do
				fs.writeStringToFile(root .. "/" .. name, tostring(i) .. "\r\n")
			end
			local expected = process.run({ "git", "-C", root, "hash-object", "--", table.unpack(names) })
			assert(CommandResult.passed(expected), expected.stderr)
			local source: GitBatch.Host = {
				git = "git",
				batch = function(argv, input)
					local file = root .. "/input"
					fs.writeStringToFile(file, input)
					local result = process.run({ "sh", "-c", 'exec "$@" < "$0"', file, table.unpack(argv) })
					if not CommandResult.passed(result) then
						return nil, result.stderr
					end
					return result.stdout, nil
				end,
			}
			local hashes = assert(GitBatch.hashWorkingTreeFiles(source, root, names))
			expect(table.concat(hashes, "\n") .. "\n"):toBe(expected.stdout)
			local missing, reason = GitBatch.hashWorkingTreeFiles(source, root, { names[1], "absent" })
			expect(missing == nil and reason ~= nil):toBe(true)
			return true
		end)
	end)
	test.it("reads the exact remote branch without fetching its objects", function()
		TemporaryDirectory.run(TemporaryDirectory.root(), "execute-remote-ref", function(root)
			local function run(argv: { string }): string
				local result = process.run(argv)
				assert(CommandResult.passed(result), result.stderr)
				return (result.stdout:gsub("%s+$", ""))
			end
			local remote = root .. "/remote"
			run({ "git", "init", "-q", "-b", "main", remote })
			local identity = { "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid" }
			local function commit(message: string): string
				local argv = { "git", "-C", remote }
				table.move(identity, 1, #identity, #argv + 1, argv)
				for _, part in { "commit", "-q", "--allow-empty", "-m", message } do
					table.insert(argv, part)
				end
				run(argv)
				return run({ "git", "-C", remote, "rev-parse", "HEAD" })
			end
			local first = commit("first")
			run({ "git", "-C", remote, "branch", "feature/main" })
			local second = commit("second")
			local source: GitBatch.Host = {
				git = "git",
				batch = function(argv)
					local result = process.run(argv)
					if not CommandResult.passed(result) then
						return nil, result.stderr
					end
					return result.stdout, nil
				end,
			}
			expect((GitBatch.remoteRef(source, remote, "main"))):toBe(second)
			expect((GitBatch.remoteRef(source, remote, "feature/main"))):toBe(first)
			local missing, reason = GitBatch.remoteRef(source, remote, "absent")
			expect(missing == nil):toBe(true)
			expect(reason):toBe("remote_ref_missing:absent")
			local failed, failure = GitBatch.remoteRef(source, root .. "/absent", "main")
			expect(failed == nil):toBe(true)
			expect(failure):toContain("remote_batch_failed:")
			return true
		end)
	end)
end
