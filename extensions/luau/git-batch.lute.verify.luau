--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local spec = require("../../tools/spec")
local TemporaryDirectory = require("@verify/src/checks").temporaryDirectory
local Extensions = require("../../tools/test-extensions")
local GitBatch = require("./git-batch")
local CommandResult = require("../../tools/lib/command-result")
local function batch(argv: { string }): (string?, string?)
	local result = process.run(argv)
	if not CommandResult.passed(result) then
		return nil, result.stderr
	end
	return result.stdout, nil
end
return spec(function(it, expect)
	it("matches Git filters and unusual file names and fails atomically on missing files", function()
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
					return batch({ "sh", "-c", 'exec "$@" < "$0"', file, table.unpack(argv) })
				end,
			}
			local hashes = assert(GitBatch.hashWorkingTreeFiles(source, root, names))
			expect(table.concat(hashes, "\n") .. "\n"):toBe(expected.stdout)
			local missing, reason = GitBatch.hashWorkingTreeFiles(source, root, { names[1], "absent" })
			expect(missing == nil and reason ~= nil):toBe(true)
			return true
		end)
	end)
	it("reads the exact remote branch without fetching its objects", function()
		TemporaryDirectory.run(TemporaryDirectory.root(), "execute-remote-ref", function(root)
			local function run(argv: { string }): string
				local result = process.run(argv)
				assert(CommandResult.passed(result), result.stderr)
				return (result.stdout:gsub("%s+$", ""))
			end
			local remote = root .. "/remote"
			run({ "git", "init", "-q", "-b", "main", remote })
			run({ "git", "-C", remote, "config", "user.name", "Fixture" })
			run({ "git", "-C", remote, "config", "user.email", "fixture@example.invalid" })
			local function commit(message: string): string
				run({ "git", "-C", remote, "commit", "-q", "--allow-empty", "-m", message })
				return run({ "git", "-C", remote, "rev-parse", "HEAD" })
			end
			local first = commit("first")
			run({ "git", "-C", remote, "branch", "feature/main" })
			local second = commit("second")
			local source: GitBatch.Host = { git = "git", batch = batch }
			expect((GitBatch.remoteRef(source, remote, "main"))):toBe(second)
			expect((GitBatch.remoteRef(source, remote, "feature/main"))):toBe(first)
			Extensions.expectRefusal("remote_ref_missing:absent", GitBatch.remoteRef(source, remote, "absent"))
			local failed, failure = GitBatch.remoteRef(source, root .. "/absent", "main")
			expect(failed == nil):toBe(true)
			expect(failure):toContain("remote_batch_failed:")
			return true
		end)
	end)
end)
