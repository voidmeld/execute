--!strict

local Files = require("./lib/revision-files")
local spec = require("./spec")

return spec(function(it, expect)
	local revision = string.rep("a", 40)
	it("shares blob and missing reads within a revision", function()
		local files = Files.new({
			read = function(key)
				error(key)
			end,
			batch = function(keys)
				expect(keys):toEqual({ revision .. ":file", revision .. ":absent" })
				return "aa blob 3\na\0b\n" .. keys[2] .. " missing\n"
			end,
			resolve = string.upper,
		})
		files.prefetch(revision, { "file", "absent", "file", "line\nbreak" })
		expect(files.read(revision, "file")):toBe("A\0B")
		expect(files.read(revision, "absent") == nil):toBe(true)
		files.prefetch(revision, { "file", "absent" })
	end)
	it("falls back after truncated batches and rereads mutable names", function()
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
		expect(files.read(revision, "file")):toBe("1")
		expect(files.read(revision, "file")):toBe("1")
		expect(files.read("HEAD", "file")):toBe("2")
		expect(files.read("HEAD", "file")):toBe("3")
	end)
end)
