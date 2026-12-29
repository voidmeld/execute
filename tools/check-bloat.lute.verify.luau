--!strict
local BloatCheck = require("./lib/bloat-check")
local fs = require("@std/fs")
local process = require("@std/process")
local spec = require("./spec")
local function rows(count: number, line: string): string
	return string.rep(line .. "\n", count)
end
return spec(function(it, expect, describe, inDirectory)
	describe("bloat check", function()
		inDirectory("runs a policy file over tracked and new files and explains each refusal", "bloat", function(root)
			local tool = tostring(process.cwd()) .. "/tools/check-bloat.luau"
			local function run(...: string): process.ProcessResult
				return process.run({ tostring(process.execPath()), "run", tool, ... }, { cwd = root })
			end
			assert(process.run({ "git", "init", "-q", root }).ok)
			fs.createDirectory(root .. "/tools")
			fs.writeStringToFile(root .. "/.gitignore", "ignored.luau\n")
			fs.writeStringToFile(root .. "/ignored.luau", rows(50, "x()"))
			fs.writeStringToFile(root .. "/main.luau", rows(4, "x()"))
			fs.writeStringToFile(
				root .. "/tools/bloat.policy",
				'return { files = { { match = "*.luau", lines = 4 } }, trees = { ["."] = 9 } }\n'
			)
			assert(process.run({ "git", "add", "main.luau" }, { cwd = root }).ok)
			local pass, cacheFile = run(), root .. "/.git/execute-bloat-cache.json"
			expect({ pass.ok, pass.stdout, fs.exists(cacheFile), run().stdout }):toEqual({
				true,
				"tree . 6/9\ncheck-bloat: ok (3 files, 6 lines)\n",
				true,
				pass.stdout,
			})
			fs.writeStringToFile(cacheFile, "{bad")
			expect({ run().stdout, fs.readFileToString(cacheFile) ~= "{bad" }):toEqual({ pass.stdout, true })
			fs.writeStringToFile(root .. "/new.luau", rows(5, "x()"))
			local fail = run("tools/bloat.policy")
			expect(fail.exitcode):toBe(1)
			expect(fail.stdout):toContain("new.luau:1: file-ceiling 5 lines exceed 4; split or shorten the file\n")
			expect(fail.stdout):toContain(".:1: tree-ceiling 11 lines exceed 9; remove 2 from the tree\n")
			expect(fail.stdout):toContain("check-bloat.luau tools/bloat.policy\n")
			local cachedFail = run("tools/bloat.policy")
			expect({ cachedFail.exitcode, cachedFail.stdout }):toEqual({ 1, fail.stdout })
			fs.remove(root .. "/new.luau")
			local fresh = process.run(
				{ tostring(process.execPath()), "run", tool, "tools/bloat.policy" },
				{ cwd = root, env = { EXECUTE_BLOAT_FRESH = "1" } }
			)
			expect(fresh.ok and fresh.stdout == pass.stdout):toBe(true)
			fs.writeStringToFile(root .. "/tools/bloat.policy", "return { files = os.clock() }\n")
			local refusals = {
				{ "tools/bloat.policy", "tools/bloat.policy:" },
				{ "gone.policy", "missing policy file" },
				{ "--help", "usage:" },
			}
			for _, case in refusals do
				local refused = run(case[1])
				expect(refused.ok):toBe(false)
				expect(refused.stdout .. refused.stderr):toContain(case[2])
			end
		end)
		it("matches uncached audit bit-for-bit across cache hits, edits, deletes and policy changes", function()
			local base = {
				exclude = { "vendor/" },
				files = { { match = "**/*.luau", lines = 3 } },
				ratchets = { ["legacy.luau"] = 5 },
				trees = { ["."] = 15, docs = 4 },
				dates = { match = { "docs/" } },
			}
			local files: { [string]: string }, keys: { [string]: string } =
				{
					["ok.luau"] = rows(2, "x()"),
					["big.luau"] = rows(4, "x()"),
					["legacy.luau"] = rows(5, "x()"),
					["docs/a.md"] = "Note 2026-01-02\n",
					["bin.dat"] = "\0" .. rows(10, "x"),
					["vendor/x.luau"] = rows(20, "x()"),
				}, {}
			for p in files do
				keys[p] = "k1:" .. p
			end
			local function check(polValue: unknown, prior: BloatCheck.Cache?): (BloatCheck.Cache, { string })
				local pol, paths: { string }, readLog: { string } = BloatCheck.policy(polValue), {}, {}
				for p in files do
					table.insert(paths, p)
				end
				local cached, nextCache = BloatCheck.auditCached(pol, paths, function(p)
					table.insert(readLog, p)
					return files[p]
				end, function(p)
					return keys[p]
				end, prior)
				expect(cached):toEqual(BloatCheck.audit(pol, paths, function(p)
					return files[p]
				end))
				return nextCache, readLog
			end
			local c1, r1 = check(base, nil)
			local c2, r2 = check(base, c1)
			files["ok.luau"], keys["ok.luau"] = rows(4, "x()"), "k2:ok.luau"
			local c3, r3 = check(base, c2)
			files["legacy.luau"], keys["legacy.luau"] = nil, nil
			local c4, r4 = check(base, c3)
			local tighter = table.clone(base)
			tighter.files = { { match = "**/*.luau", lines = 2 } }
			local _, r5 = check(tighter, c4)
			local summary = { #r1, #r2, table.concat(r3, ","), #r4, c4.entries["legacy.luau"] == nil, #r5 }
			expect(summary):toEqual({ 5, 0, "ok.luau", 0, true, 4 })
			expect(BloatCheck.fingerprint(BloatCheck.policy(tighter))).never:toBe(c4.policy)
		end)
	end)
end)
