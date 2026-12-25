--!strict

local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local CommandFake = require("./command-fake")
local GitBatch = require("./git-batch")
local Candidate = require("../../tools/lib/release-candidate")
local CommandResult = require("../../tools/lib/command-result")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	local result = CommandFake.result

	test.it("checks a release candidate entirely in memory", function()
		local fake = CommandFake.new({
			{ argv = { "git", "-C", ".", "rev-parse", "--verify", "HEAD^{commit}" }, result = result("tip\n") },
			{ argv = { "git", "-C", ".", "ls-files", "-v" }, result = result("H file\n") },
			{ argv = { "git", "-C", ".", "status", "--porcelain", "--untracked-files=all" }, result = result("") },
		})
		local reader = Candidate.reader(".", fake.run, function(path)
			return if path == "./file" then "digest" else nil
		end)
		expect(Candidate.problem({ commit = "tip", files = { file = "digest" } }, reader) == nil):toBe(true)
		fake.assertDone()
	end)

	test.it("replays moving refs and process failures with independent snapshots", function()
		local argv = { "git", "rev-parse", "HEAD" }
		local fake = CommandFake.new({
			{ argv = argv, cwd = "lane", result = result("base") },
			{ argv = argv, cwd = "lane", result = result("tip") },
			{ argv = { "check" }, result = result("partial", "failed") },
		})
		expect(fake.run(argv, { cwd = "lane" }).stdout):toBe("base")
		expect(fake.run(argv, { cwd = "lane" }).stdout):toBe("tip")
		local failed = fake.run({ "check" })
		expect(CommandResult.code(failed)):toBe(1)
		expect(failed.stderr):toBe("failed")
		argv[1] = "changed"
		expect(fake.calls[1].argv[1]):toBe("git")
		expect(fake.calls[2].cwd):toBe("lane")
		fake.assertDone()
	end)

	test.it("rejects unexpected, ambiguous and missing calls without consuming a mismatch", function()
		local fake = CommandFake.new({
			{ argv = { "a b", "c" }, cwd = "root", result = result("") },
		})
		expect(pcall(fake.assertDone)):toBe(false)
		expect(pcall(function()
			fake.run({ "a", "b c" }, { cwd = "root" })
		end)):toBe(false)
		expect(pcall(function()
			fake.run({ "a b", "c" })
		end)):toBe(false)
		fake.run({ "a b", "c" }, { cwd = "root" })
		fake.assertDone()
		expect(pcall(function()
			fake.run({ "extra" })
		end)):toBe(false)
	end)

	test.it("matches binary stdin and discards partial stdout on failure", function()
		local argv = { "git", "-C", ".", "hash-object", "--stdin-paths" }
		local fake = CommandFake.new({
			{ argv = { "cat" }, input = "a\0b", result = result("a\0b") },
			{ argv = argv, input = '"a"\n"missing"\n', result = result("partial", "missing") },
		})
		expect(pcall(fake.batch, { "cat" }, "a")):toBe(false)
		expect(fake.batch({ "cat" }, "a\0b")):toBe("a\0b")
		local hashes, reason = GitBatch.hashWorkingTreeFiles(
			{ git = "git", batch = fake.batch },
			".",
			{ "a", "missing" }
		)
		expect(hashes == nil):toBe(true)
		expect(reason):toBe("working_batch_failed:missing")
		fake.assertDone()
	end)
end
