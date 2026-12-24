--!strict

local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local GitBatch = require("./git-batch")

local sha = string.rep("a", 40)
local header = sha .. " commit 1\0x\0"
local blob = sha .. " blob 3\0abc\0"
local missing = sha .. ":generated missing\0"

local function host(output: string?): GitBatch.Host
	return {
		git = "/tools/git",
		batch = function()
			return output, "timeout"
		end,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	test.it("hashes 500 unique paths in one call and reports exact drift", function()
		local paths: { string } = {}
		for index = 1, 500 do
			table.insert(paths, "dir/file " .. index)
		end
		local calls = 0
		local source = host(nil)
		source.batch = function(argv, input)
			calls += 1
			expect(argv):toEqual({ "/tools/git", "--no-replace-objects", "cat-file", "--batch", "-Z" })
			expect(input):toBe(sha .. "^{commit}\0" .. sha .. ":" .. table.concat(paths, "\0" .. sha .. ":") .. "\0")
			return header .. blob:rep(500), nil
		end
		local expected = assert(GitBatch.digests(source, sha, paths))
		expect(calls):toBe(1)
		expect(expected[paths[500]]):toBe("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
		table.sort(paths)
		expect(GitBatch.problem(source, sha, expected) == nil):toBe(true)
		expected[paths[17]] = "changed"
		expect(GitBatch.problem(source, sha, expected)):toBe("candidate_file_changed:" .. paths[17])
		expect(calls):toBe(3)
	end)

	test.it("deduplicates binary files and resolves only tracked bytes", function()
		local source = host(header .. sha .. " blob 3\0a\0\n\0" .. missing)
		source.resolve = string.upper
		source.fallback = function(path)
			expect(path):toBe("generated")
			return ""
		end
		local path = "line\nbreak"
		local files = assert(GitBatch.read(source, sha, { path, path, "generated" }))
		expect(files):toEqual({ [path] = "A\0\n", generated = "" })
	end)

	test.it("distinguishes missing files, trees, broken batches and unavailable commits", function()
		local function problem(output: string?): string?
			return GitBatch.problem(host(output), sha, { generated = "hash" })
		end
		expect(problem(header .. missing)):toBe("candidate_file_missing:generated")
		expect(problem(header .. sha .. " tree 0\0\0")):toBe("candidate_file_not_blob:generated")
		expect(problem(header .. blob:sub(1, -2))):toBe("candidate_batch_invalid")
		expect(problem(header .. blob .. blob)):toBe("candidate_batch_invalid")
		expect(problem(nil)):toBe("candidate_batch_failed:timeout")
		expect(problem(sha .. "^{commit} missing\0" .. missing)):toBe("candidate_commit_missing:" .. sha)
	end)

	test.it("avoids Git for empty or invalid requests", function()
		local source = host(nil)
		expect(GitBatch.problem(source, sha, {}) == nil):toBe(true)
		expect(GitBatch.problem(source, "HEAD", {})):toBe("candidate_commit_invalid")
		for _, path in { "", "/file", "../file", "a/../file", "a\0b" } do
			expect(GitBatch.problem(source, sha, { [path] = "" })):toBe("candidate_path_invalid:" .. path)
		end
	end)
end
