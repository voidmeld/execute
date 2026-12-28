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
	test.it("hashes unique working files once and restores positional duplicates", function()
		local source = host(nil)
		local calls = 0
		local second = string.rep("b", 40)
		source.batch = function(argv, input)
			calls += 1
			expect(argv):toEqual({ "/tools/git", "-C", "my root", "hash-object", "--stdin-paths" })
			expect(input):toBe('"z"\n"-a \\"\\\\\\r\\n\t"\n')
			return sha .. "\r\n" .. second .. "\r\n", nil
		end
		local paths: { string } = {}
		for i = 1, 500 do
			paths[i] = if i % 2 == 1 then "z" else '-a "\\\r\n\t'
		end
		local hashes = assert(GitBatch.hashWorkingTreeFiles(source, "my root", paths))
		expect(calls):toBe(1)
		expect(#hashes):toBe(#paths)
		for i, hash in hashes do
			expect(hash):toBe(if i % 2 == 1 then sha else second)
		end
	end)

	test.it("accepts long blob IDs and rejects incomplete or malformed batches", function()
		local long = string.rep("c", 64)
		local function hash(output: string?)
			return GitBatch.hashWorkingTreeFiles(host(output), ".", { "a", "b" })
		end
		expect(assert(hash(long .. "\n" .. long .. "\n"))):toEqual({ long, long })
		for _, output in
			{
				"",
				sha,
				sha .. "\n\n" .. sha,
				sha .. "\n" .. long,
				(sha .. "\n"):rep(3),
				sha .. "\n" .. string.rep("g", 40),
			}
		do
			local hashes, reason = hash(output)
			expect(hashes == nil):toBe(true)
			expect(reason):toBe("working_batch_invalid")
		end
		local hashes, reason = hash(nil)
		expect(hashes == nil):toBe(true)
		expect(reason):toBe("working_batch_failed:timeout")
	end)

	test.it("skips Git for empty batches and rejects invalid working paths before dispatch", function()
		local source = host(nil)
		source.batch = function(): (string?, string?)
			error("unexpected Git")
		end
		expect(assert(GitBatch.hashWorkingTreeFiles(source, ".", {}))):toEqual({})
		for _, path in { "", "a\0b", "../escape", "/absolute", "dir/../escape" } do
			local hashes, reason = GitBatch.hashWorkingTreeFiles(source, ".", { "a", path })
			expect(hashes == nil):toBe(true)
			expect(reason):toBe("working_path_invalid:" .. path)
		end
	end)

	test.it("verifies tracked blobs via batch-check tree identity and hashes only dynamic or extra paths", function()
		local tree = string.rep("b", 40)
		local calls: { { string } } = {}
		local batchInputs: { string } = {}
		local source = host(nil)
		source.fallback = function(path)
			return if path == "generated.rbxl" then "abc" else nil
		end
		source.batch = function(argv, input)
			table.insert(calls, argv)
			table.insert(batchInputs, input)
			if table.find(argv, "--batch-check") then
				return sha
					.. " commit 1\0"
					.. tree
					.. " tree 1\0"
					.. sha
					.. ":generated.rbxl missing\0"
					.. sha
					.. " blob 3\0"
					.. sha
					.. " blob 3\0",
					nil
			end
			return header .. sha .. ":generated.rbxl missing\0" .. blob, nil
		end
		local expected: GitBatch.Contents = {
			["tracked.luau"] = "ignored-since-tree-matches",
			["lfs.png"] = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
			["generated.rbxl"] = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
		}
		expect(GitBatch.verifyTree(source, sha, tree, expected, { "lfs.png" }) == nil):toBe(true)
		expect(#calls):toBe(2)
		expect(calls[1]):toEqual({ "/tools/git", "--no-replace-objects", "cat-file", "--batch-check", "-Z" })
		expect(batchInputs[2]):toBe(sha .. "^{commit}\0" .. sha .. ":generated.rbxl\0" .. sha .. ":lfs.png\0")

		local treeDrift = host(sha .. " commit 1\0" .. string.rep("c", 40) .. " tree 1\0" .. sha .. " blob 3\0")
		expect(GitBatch.verifyTree(treeDrift, sha, tree, { ["a.luau"] = "x" })):toBe("candidate_checkout_changed")

		local notBlob = host(sha .. " commit 1\0" .. tree .. " tree 1\0" .. tree .. " tree 0\0")
		expect(GitBatch.verifyTree(notBlob, sha, tree, { ["dir"] = "x" })):toBe("candidate_file_not_blob:dir")

		expect(GitBatch.verifyTree(source, sha, "bad", { ["a.luau"] = "x" })):toBe("candidate_tree_invalid")
	end)

	test.it("reads one exact remote branch in a single ls-remote call", function()
		local long = string.rep("c", 64)
		local calls = 0
		local source = host(nil)
		source.batch = function(argv, input)
			calls += 1
			expect(argv):toEqual({ "/tools/git", "ls-remote", "--heads", "origin", "main" })
			expect(input):toBe("")
			return long .. "\trefs/heads/feature/main\n" .. sha .. "\trefs/heads/main\n", nil
		end
		local revision, reason = GitBatch.remoteRef(source, "origin", "main")
		expect(revision):toBe(sha)
		expect(reason == nil):toBe(true)
		expect(calls):toBe(1)
		expect((GitBatch.remoteRef(host(long .. "\trefs/heads/a/b\r\n"), "origin", "a/b"))):toBe(long)
	end)

	test.it("reports failed, missing, ambiguous and malformed remote replies", function()
		local line = sha .. "\trefs/heads/main\n"
		local cases: { { output: string?, reason: string } } = {
			{ output = nil, reason = "remote_batch_failed:timeout" },
			{ output = "", reason = "remote_ref_missing:main" },
			{ output = sha .. "\trefs/heads/feature/main\n", reason = "remote_ref_missing:main" },
			{ output = sha .. "\trefs/tags/main\n", reason = "remote_ref_missing:main" },
			{ output = line .. line, reason = "remote_ref_ambiguous:main" },
			{ output = sha:sub(2) .. "\trefs/heads/main\n", reason = "remote_batch_invalid" },
			{ output = string.rep("g", 40) .. "\trefs/heads/main\n", reason = "remote_batch_invalid" },
			{ output = line .. "unexpected\n", reason = "remote_batch_invalid" },
		}
		for _, case in cases do
			local revision, reason = GitBatch.remoteRef(host(case.output), "origin", "main")
			expect(revision == nil):toBe(true)
			expect(reason):toBe(case.reason)
		end
	end)

	test.it("rejects unsafe remote arguments before Git runs", function()
		local source = host(nil)
		source.batch = function(): (string?, string?)
			error("unexpected Git")
		end
		for _, value in { "", "-x", "--upload-pack=x", "a b", "a\tb", "a\nb", "a\0b" } do
			local remote, remoteReason = GitBatch.remoteRef(source, value, "main")
			expect(remote == nil):toBe(true)
			expect(remoteReason):toBe("remote_name_invalid")
			local ref, refReason = GitBatch.remoteRef(source, "origin", value)
			expect(ref == nil):toBe(true)
			expect(refReason):toBe("remote_ref_invalid:" .. value)
		end
	end)
end
