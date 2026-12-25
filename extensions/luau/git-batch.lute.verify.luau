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
end
