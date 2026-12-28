--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Ratchet = require("./lib/analysis-ratchet")

local OUTPUT = table.concat({
	"[INFO] Loading configuration",
	"/work/src/a.luau(1,2): TypeError: first",
	"/work/src/a.luau(1,2): TypeError: first",
	"/work/src/a.luau [Shared/A](9,1): TypeError: second",
	"/work/build/out.luau(3,1): SyntaxError: generated",
	"src\\b.luau(4,4): SyntaxError: third",
	"src/b.luau(5,4): LocalUnused: not an error",
}, "\n")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("analysis ratchet", function()
		it("counts distinct errors by relative file and honours the scope", function()
			expect(Ratchet.errors(OUTPUT, { root = "/work", ignored = { "build/" } })):toEqual({
				["src/a.luau"] = 2,
				["src/b.luau"] = 1,
			})
			local selected = Ratchet.errors(OUTPUT, { root = "/work", targets = { "/work/src/b.luau" } })
			expect(selected):toEqual({ ["src/b.luau"] = 1 })
			expect(Ratchet.total(Ratchet.errors("TypeError: no location"))):toBe(1)
		end)

		it("ranks only growth, so an improvement elsewhere cannot hide a new error", function()
			local before = { ["a.luau"] = 5, ["b.luau"] = 1 }
			local after = { ["a.luau"] = 1, ["b.luau"] = 2, ["c.luau"] = 3 }
			expect(Ratchet.growth(after, before)):toEqual({
				{ file = "c.luau", delta = 3 },
				{ file = "b.luau", delta = 1 },
			})
			expect(Ratchet.growth(before, before)):toEqual({})
		end)

		it("prints only diagnostics absent from a baseline in another root", function()
			local baseline = "/base/a.luau(1,1): TypeError: old"
			local output = "/work/a.luau(1,1): TypeError: old\n/work/a.luau(2,1): TypeError: new\n[INFO] done"
			expect(Ratchet.fresh(output, "/work", baseline, "/base")):toEqual({
				"/work/a.luau(2,1): TypeError: new",
			})
		end)

		it("retries a crashed analyzer and never trusts an unexplained failure", function()
			local codes = { 139, 0 }
			local logs: { string } = {}
			local calls = 0
			local crashed = Ratchet.analyze(function()
				calls += 1
				return { exitcode = codes[calls], stdout = "", stderr = "" }
			end, function(line)
				table.insert(logs, line)
			end)
			expect(crashed.finished):toBe(true)
			expect(#logs):toBe(1)
			local function finish(result: Ratchet.Result): boolean
				return Ratchet.analyze(function()
					return result
				end, function() end, 2).finished
			end
			expect(finish({ exitcode = 1, stdout = "", stderr = "missing file" })):toBe(false)
			expect(finish({ exitcode = 1, stdout = "a.luau(1,1): TypeError: x", stderr = "" })):toBe(true)
			expect(finish({ exitcode = 0, stdout = "[ERROR] no definitions", stderr = "" })):toBe(false)
			expect(finish({ exitcode = 0, stdout = "", stderr = "", timedOut = true })):toBe(false)
		end)

		it("holds the repository ceiling and refuses to raise it", function()
			expect((Ratchet.ceiling(4, "4\n", "5"))):toBe(true)
			expect((Ratchet.ceiling(5, "4\n"))):toBe(false)
			local _, raised = Ratchet.ceiling(0, "6", "5")
			expect(raised):toBe("analysis_ceiling_raised:6>5")
			local _, invalid = Ratchet.ceiling(0, "many")
			expect(invalid):toBe("analysis_ceiling_invalid")
			local _, previous = Ratchet.ceiling(0, "1", "")
			expect(previous):toBe("analysis_ceiling_previous_invalid")
		end)
	end)
end
