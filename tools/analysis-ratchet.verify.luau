--!strict
local spec = require("./spec")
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

return spec(function(it, expect, describe)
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

		it("skips unnecessary baselines and reuses or recovers a locked baseline worktree", function()
			local n = Ratchet.needsBaseline
			expect({ n({}, 0), n({}, 10), n({ ["a.luau"] = 2 }, 0), n({ ["a.luau"] = 2 }, 5), (pcall(n, {}, -1)) }):toEqual({
				false,
				false,
				false,
				true,
				false,
			})
			local calls: { string }, lastLock, removed = {}, "", 0
			local base, present, failCheckout = "/common/execute-ratchet-baseline", false, false
			local opts: Ratchet.BaselineOptions = {
				repo = "/repo",
				commit = "abc123",
				exists = function(p)
					return present and p == base .. "/.git"
				end,
				remove = function()
					removed, present = removed + 1, false
				end,
				withLock = function(path, body)
					local ok, err = pcall(body)
					lastLock = "out:" .. path
					assert(ok, tostring(err))
				end,
				run = function(argv, cwd)
					table.insert(calls, cwd .. ":" .. table.concat(argv, " "))
					if argv[2] == "rev-parse" then
						return { exitcode = 0, stdout = "/common\n", stderr = "" }
					elseif argv[2] == "checkout" and failCheckout then
						return { exitcode = 1, stdout = "", stderr = "corrupt" }
					end
					present = present or (argv[2] == "worktree" and argv[3] == "add")
					return { exitcode = 0, stdout = "", stderr = "" }
				end,
			}
			local function id(d: string): string
				return d
			end
			expect(Ratchet.withBaselineWorktree(opts, id)):toBe(base)
			expect(table.concat(calls, ";")):toBe(
				`/repo:git rev-parse --path-format=absolute --git-common-dir;/repo:git worktree prune;/repo:git worktree add --detach --force {base} abc123`
			)
			table.clear(calls)
			opts.commit, opts.gitCommonDir = "def456", "/common"
			expect(Ratchet.withBaselineWorktree(opts, id)):toBe(base)
			expect(table.concat(calls, ";")):toBe(`{base}:git checkout --detach --force def456;{base}:git clean -fd`)
			table.clear(calls)
			opts.commit, failCheckout = "789abc", true
			expect(Ratchet.withBaselineWorktree(opts, id)):toBe(base)
			expect({ removed, calls[3] }):toEqual({ 2, `/repo:git worktree add --detach --force {base} 789abc` })
			failCheckout = false
			local ok, err = pcall(Ratchet.withBaselineWorktree, opts, function(): string
				error("boom", 0)
			end)
			opts.commit = "--bad"
			expect({
				not ok and tostring(err):find("boom", 1, true) ~= nil,
				lastLock,
				(pcall(Ratchet.withBaselineWorktree, opts, id)),
			}):toEqual({ true, "out:" .. base .. ".lock", false })
		end)
	end)
end)
