--!strict

local Files = require("./lib/revision-files")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local revision = string.rep("a", 40)
	test.it("shares blob and missing reads within a revision", function()
		local files = Files.new({
			read = function(key)
				error(key)
			end,
			batch = function(keys)
				test.expect(keys):toEqual({ revision .. ":file", revision .. ":absent" })
				return "aa blob 3\na\0b\n" .. keys[2] .. " missing\n"
			end,
			resolve = string.upper,
		})
		files.prefetch(revision, { "file", "absent", "file", "line\nbreak" })
		test.expect(files.read(revision, "file")):toBe("A\0B")
		test.expect(files.read(revision, "absent") == nil):toBe(true)
		files.prefetch(revision, { "file", "absent" })
	end)
	test.it("falls back after truncated batches and rereads mutable names", function()
		local reads = 0
		local files = Files.new({
			read = function()
				reads += 1
				return tostring(reads)
			end,
			batch = function()
				return "aa blob 20\nincomplete"
			end,
			resolve = tostring,
		})
		files.prefetch(revision, { "file" })
		test.expect(files.read(revision, "file")):toBe("1")
		test.expect(files.read(revision, "file")):toBe("1")
		test.expect(files.read("HEAD", "file")):toBe("2")
		test.expect(files.read("HEAD", "file")):toBe("3")
	end)
end
