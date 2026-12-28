--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Derived = require("./lib/derived-cache")

type World = { files: { [string]: string }, runs: number, failing: boolean, silent: boolean }

local function world(): World
	return { files = {}, runs = 0, failing = false, silent = false }
end

local function under(files: { [string]: string }, path: string): { string }
	local found: { string } = {}
	for name in files do
		if name == path or name:sub(1, #path + 1) == path .. "/" then
			table.insert(found, name)
		end
	end
	return found
end

local function host(state: World): Derived.Host
	local files = state.files
	return {
		read = function(path)
			return files[path]
		end,
		write = function(path, contents)
			files[path] = contents
		end,
		exists = function(path)
			return #under(files, path) > 0
		end,
		list = function(directory)
			local names: { [string]: boolean } = {}
			for _, path in under(files, directory) do
				names[assert(path:sub(#directory + 2):match("^[^/]+"))] = true
			end
			local entries: { Derived.Entry } = {}
			for name in names do
				table.insert(entries, { name = name, modified = tonumber(name:match("(%d+)$") or "") or 0 })
			end
			return entries
		end,
		copy = function(from, to)
			files[to] = assert(files[from], "missing " .. from)
		end,
		move = function(from, to)
			for _, path in under(files, from) do
				files[to .. path:sub(#from + 1)] = files[path]
				files[path] = nil
			end
		end,
		remove = function(path)
			for _, name in under(files, path) do
				files[name] = nil
			end
		end,
		run = function(command)
			state.runs += 1
			if state.failing then
				return { exitcode = 2, stdout = "", stderr = "compiler refused" }
			elseif not state.silent then
				files[command[2]] = "made " .. state.runs
			end
			return { exitcode = 0, stdout = "", stderr = "" }
		end,
		unique = function()
			return "1"
		end,
	}
end

local CACHE: Derived.Cache = { stamps = "stamps", root = "cache", keep = 2, limit = 2 }
local UNIT: Derived.Unit = {
	key = "ids",
	outputs = { "out/ids.luau" },
	commands = { { "make", "out/ids.luau" } },
	seed = "return {}\n",
}

local function digestOf(value: string): (Derived.Unit) -> string
	return function()
		return value
	end
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("derived cache", function()
		local function only(state: World, mode: Derived.Mode, digest: string, unit: Derived.Unit?): Derived.Outcome
			return Derived.stage(host(state), CACHE, mode, { unit or UNIT }, digestOf(digest))[1]
		end

		it("builds once, then reuses, restores and rebuilds by input digest", function()
			local state = world()
			expect(only(state, "ensure", "a1").status):toBe("built")
			expect(only(state, "ensure", "a1").status):toBe("current")
			expect(only(state, "ensure", "b2").status):toBe("built")
			expect(only(state, "ensure", "a1").status):toBe("restored")
			expect(state.files["out/ids.luau"]):toBe("made 1")
			expect(state.runs):toBe(2)
			expect(only(state, "rebuild", "a1").status):toBe("built")
			expect(state.runs):toBe(3)
		end)

		it("reports stale outputs in check mode without writing", function()
			local state = world()
			expect(only(state, "check", "a1").status):toBe("stale")
			expect(next(state.files)):toBe(nil)
			only(state, "ensure", "a1")
			state.files["out/ids.luau"] = nil
			expect(only(state, "check", "a1").status):toBe("stale")
		end)

		it("leaves no output or stamp after a failed or silent generator", function()
			local state = world()
			state.failing = true
			local failed = only(state, "ensure", "a1")
			expect(failed.status):toBe("failed")
			expect(failed.detail:find("compiler refused", 1, true) ~= nil):toBe(true)
			state.failing, state.silent = false, true
			expect(only(state, "ensure", "a1").detail):toBe("out/ids.luau was not generated")
			expect(next(state.files)):toBe(nil)
		end)

		it("treats an unexpected file in an owned directory as stale and clears it", function()
			local state = world()
			local unit: Derived.Unit =
				{ key = "parts", outputs = { "parts/1" }, commands = { { "make", "parts/1" } }, directory = "parts" }
			only(state, "ensure", "a1", unit)
			state.files["parts/old"] = "left over"
			expect(only(state, "check", "a1", unit).status):toBe("stale")
			expect(only(state, "ensure", "a1", unit).status):toBe("restored")
			expect(state.files["parts/old"]):toBe(nil)
		end)

		it("trims the oldest entries of one unit and keeps other names", function()
			local state = world()
			for _, name in { "ids-a1", "ids-a2", "ids-a3", "ids-more-a4", "ids-a5.staging.1" } do
				state.files["cache/" .. name .. "/1"] = name
			end
			expect(Derived.trim(host(state), CACHE, UNIT)):toBe(1)
			expect(state.files["cache/ids-a1/1"]):toBe(nil)
			expect(state.files["cache/ids-more-a4/1"]):toBe("ids-more-a4")
			expect(state.files["cache/ids-a5.staging.1/1"]):toBe("ids-a5.staging.1")
		end)

		it("stops before a later stage when an earlier unit fails", function()
			local state = world()
			state.failing = true
			local outcomes, ready = Derived.run(host(state), CACHE, "ensure", { { UNIT }, { UNIT } }, digestOf("a1"))
			expect(#outcomes):toBe(1)
			expect(ready):toBe(false)
			local checked = Derived.run(host(state), CACHE, "check", { { UNIT }, { UNIT } }, digestOf("a1"))
			expect(#checked):toBe(2)
		end)

		it("binds the digest to inputs, tools and commands but not input order", function()
			local function identity(value: string): string
				return value
			end
			local a: Derived.Input, b: Derived.Input = { path = "a", digest = "1" }, { path = "b", digest = "2" }
			local base = Derived.digest(UNIT, { a, b }, { "tool 1" }, identity)
			expect(Derived.digest(UNIT, { b, a }, { "tool 1" }, identity)):toBe(base)
			expect(Derived.digest(UNIT, { a }, { "tool 1" }, identity) == base):toBe(false)
			expect(Derived.digest(UNIT, { a, b }, { "tool 2" }, identity) == base):toBe(false)
			local changed = table.clone(UNIT)
			changed.commands = { { "make", "--fast", "out/ids.luau" } }
			expect(Derived.digest(changed, { a, b }, { "tool 1" }, identity) == base):toBe(false)
		end)
	end)
end
