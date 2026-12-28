--!strict

local PassRecords = require("./pass-records")
local spec = require("../../tools/spec")

local function memory(clock: { now: number }): (PassRecords.Store, { [string]: string })
	local files: { [string]: string } = {}
	local times: { [string]: number } = {}
	local store: PassRecords.Store = {
		read = function(path: string): string?
			return files[path]
		end,
		write = function(path: string, text: string)
			files[path] = text
			times[path] = clock.now
		end,
		list = function(directory: string): { PassRecords.Listed }
			local seen: { [string]: PassRecords.Listed } = {}
			for path, modified in times do
				local rest = path:sub(#directory + 2)
				if path:sub(1, #directory + 1) == directory .. "/" then
					local name = assert(rest:match("^[^/]+"))
					local entry = seen[name] or { name = name, directory = rest ~= name, modified = 0 }
					entry.modified = math.max(entry.modified, modified)
					seen[name] = entry
				end
			end
			local listed: { PassRecords.Listed } = {}
			for _, entry in seen do
				table.insert(listed, entry)
			end
			return listed
		end,
		remove = function(path: string)
			for file in table.clone(files) do
				if file == path or file:sub(1, #path + 1) == path .. "/" then
					files[file] = nil
					times[file] = nil
				end
			end
		end,
	}
	return store, files
end

local function git(status: string, tree: string): PassRecords.Git
	return function(args: { string }): (boolean, string)
		if args[1] == "status" then
			return true, status
		elseif args[1] == "rev-parse" and args[2] == "HEAD^{tree}" then
			return true, tree .. "\n"
		end
		return false, ""
	end
end

return spec(function(it, expect, describe)
	describe("pass records", function()
		it("keys a clean checkout by its tree and refuses dirty checkouts and fresh runs", function()
			expect(PassRecords.key(git("", "abc123"), false)):toBe("abc123")
			expect(PassRecords.key(git(" M src/a.luau\n", "abc123"), false)):toBeNil()
			expect(PassRecords.key(git("?? scratch.luau\n", "abc123"), false)):toBeNil()
			expect(PassRecords.key(git("", "abc123"), true)):toBeNil()
			expect(PassRecords.key(function()
				return false, ""
			end, false)):toBeNil()
		end)

		it("reuses a pass only for the same tree, group and runtime and prunes old trees only", function()
			local clock = { now = 1000 }
			local store, files = memory(clock)
			local records: PassRecords.Records = { store = store, root = "/passes", keepSeconds = 100 }
			store.write("/passes/abc123/ui", "runtime-1")
			expect(PassRecords.hit(records, "abc123", "ui", "runtime-1")):toBe(false)
			PassRecords.record(records, "abc123", "ui", "runtime-1")
			for index, key in
				{
					{ "abc123", "ui", "runtime-1" },
					{ "abc123", "ui", "runtime-2" },
					{ "abc123", "server", "runtime-1" },
					{ "def456", "ui", "runtime-1" },
				}
			do
				expect(PassRecords.hit(records, key[1], key[2], key[3])):toBe(index == 1)
			end
			store.write("/passes/units/ui/a", "kept")
			PassRecords.prune(records, 1050)
			expect(PassRecords.hit(records, "abc123", "ui", "runtime-1")):toBe(true)
			PassRecords.prune(records, 1200)
			expect(files["/passes/abc123/ui"]):toBeNil()
			expect(files["/passes/units/ui/a"]):toBe("kept")
			expect(pcall(PassRecords.record, records, "abc123", "../ui", "runtime-1")):toBe(false)
			expect(pcall(PassRecords.record, records, "not-a-tree", "ui", "runtime-1")):toBe(false)
		end)
	end)
end)
