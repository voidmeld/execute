--!strict
local BloatCheck = require("./lib/bloat-check")
local fs = require("@std/fs")
local process = require("@std/process")
local spec = require("./spec")

local function rows(count: number, line: string): string
	return string.rep(line .. "\n", count)
end

local function audit(value: unknown, files: { [string]: string }): { string }
	local paths: { string } = {}
	for path in files do
		table.insert(paths, path)
	end
	local found: { string } = {}
	local report = BloatCheck.audit(BloatCheck.policy(value), paths, function(path)
		return files[path]
	end)
	for _, finding in report.findings do
		table.insert(found, `{finding.path}:{finding.line} {finding.rule} {finding.detail:match("^[^;]+")}`)
	end
	return found
end

return spec(function(it, expect, describe, inDirectory)
	describe("bloat check", function()
		it("matches exact paths, directories and globs without crossing a folder on one star", function()
			for _, case in
				{
					{ "src/a.luau", "src/a.luau", "yes" },
					{ "src/a-luau", "src/a.luau", "no" },
					{ "src/deep/a.luau", "src/", "yes" },
					{ "srcs/a.luau", "src/", "no" },
					{ "src/deep/a.luau", "src/*.luau", "no" },
					{ "src/a.verify.luau", "src/*.luau", "yes" },
					{ "a.luau", "**/*.luau", "yes" },
					{ "src/deep/a.luau", "**/*.luau", "yes" },
					{ "src/deep/a.luau", "src/**/a.luau", "yes" },
					{ "src/deep/b.luau", "src/**/a.luau", "no" },
				}
			do
				expect(`{case[1]} {case[2]} {BloatCheck.matches(case[1], case[2])}`):toBe(
					`{case[1]} {case[2]} {case[3] == "yes"}`
				)
			end
		end)

		it("holds each file to the first matching ceiling and counts an unterminated last line", function()
			local policy = {
				exclude = { "vendor/" },
				files = { { match = "**/*.verify.luau", lines = 5 }, { match = "**/*.luau", lines = 3 } },
			}
			expect(audit(policy, {
				["a.luau"] = rows(3, "x()"),
				["a.verify.luau"] = rows(5, "x()"),
				["notes.md"] = rows(90, "x"),
				["vendor/a.luau"] = rows(90, "x()"),
				["empty.luau"] = "",
				["image.luau"] = "\0" .. rows(90, "x"),
			})):toEqual({})
			expect(audit(policy, {
				["a.luau"] = rows(3, "x()") .. "x()",
				["b.verify.luau"] = rows(6, "x()"),
			})):toEqual({
				"a.luau:1 file-ceiling 4 lines exceed 3",
				"b.verify.luau:1 file-ceiling 6 lines exceed 5",
			})
		end)

		it("lets a ratcheted file shrink only, and retires a ratchet that no longer applies", function()
			local policy = { files = { { match = "**", lines = 3 } }, ratchets = { ["old.luau"] = 8 } }
			local function at(lines: number): { string }
				return audit(policy, { ["old.luau"] = rows(lines, "x()") })
			end
			expect(at(8)):toEqual({})
			expect(at(9)):toEqual({ "old.luau:1 ratchet-growth 9 lines exceed the recorded 8" })
			expect(at(6)):toEqual({ "old.luau:1 ratchet-stale 6 lines are below the recorded 8" })
			expect(at(3)):toEqual({ "old.luau:1 ratchet-stale 3 lines fit the ceiling of 3" })
			expect(audit(policy, {})):toEqual({ "old.luau:1 ratchet-stale no checked file has this path" })
		end)

		it("caps each tree and the whole repository, and refuses a tree without files", function()
			local files = { ["src/a.luau"] = rows(4, "x()"), ["src/deep/b.luau"] = rows(4, "x()"), ["srcs.md"] = "x\n" }
			local trees = { ["src/"] = 8, ["src/deep"] = 4, ["."] = 9 }
			expect(audit({ trees = trees }, files)):toEqual({})
			expect(audit({ trees = { src = 7, ["."] = 8, gone = 5 } }, files)):toEqual({
				".:1 tree-ceiling 9 lines exceed 8",
				"gone:1 tree-empty no checked file is under this tree",
				"src:1 tree-ceiling 8 lines exceed 7",
			})
		end)

		it("measures only bare literal fields and lone braces", function()
			for _, line in
				{ "\t{", "\t},", 'name = "a, \\"b\\"",', "['k'] = -1.5e-3,", "[2] = 0xFF;", "on = true,", "n = 1_000," }
			do
				expect(`{line} {BloatCheck.literalShare(line)}`):toBe(`{line} 1`)
			end
			for _, line in
				{ "local a = 1", "a = b,", "a = f(1),", "a = 1 + 2,", 'a = "x" .. "y",', "a = `{b}`,", "a = {", "end" }
			do
				expect(`{line} {BloatCheck.literalShare(line)}`):toBe(`{line} 0`)
			end
			expect(BloatCheck.literalShare("a = 1,\n\n\nf()\n")):toBe(0.5)
			expect(BloatCheck.literalShare("")):toBe(0)
		end)

		it("refuses a large expanded table but not a small, compact or generated one", function()
			local dump = "return {\n" .. string.rep('\t{\n\t\tname = "a",\n\t\tcost = 3,\n\t},\n', 10) .. "}\n"
			local policy =
				{ literals = { match = { "**/*.luau" }, minLines = 20, share = 0.45, exempt = { "generated/" } } }
			expect(audit(policy, {
				["compact.luau"] = "return {\n" .. rows(40, '\trow("a", 3),') .. "}\n",
				["small.luau"] = "return {\n\ta = 1,\n}\n",
				["generated/data.luau"] = dump,
				["data.json"] = dump,
			})):toEqual({})
			expect(audit(policy, { ["data.luau"] = dump })):toEqual({
				"data.luau:1 literal-share 98% of lines spell out table literals, over 45%",
			})
		end)

		it("refuses dated entries in timeless documents outside code", function()
			local policy = { dates = { match = { "docs/" }, exempt = { "docs/history.md" } } }
			expect(audit(policy, {
				["docs/guide.md"] = "Use `2026-01-02`.\n```\n2026-01-02\n~~~\n```\nPart 12026-01-02 and 2026-13-40.\n",
				["docs/history.md"] = "2026-01-02\n",
				["notes.md"] = "2026-01-02\n",
			})):toEqual({})
			expect(audit(policy, { ["docs/log.md"] = "# Log\n\n- 2026-01-02: moved\n" })):toEqual({
				"docs/log.md:3 dated-entry 2026-01-02",
			})
		end)

		it("refuses a policy that is empty, misspelled or out of range", function()
			local cases: { { problem: string, value: unknown } } = {
				{ problem = "policy must be a table", value = nil },
				{ problem = "policy checks nothing", value = {} },
				{ problem = "unknown field file;", value = { file = {} } },
				{ problem = "files[1].match must be", value = { files = { { lines = 3 } } } },
				{ problem = "files[1].lines must be", value = { files = { { match = "**", lines = 1.5 } } } },
				{ problem = 'ratchets["a"] must be', value = { ratchets = { a = -1 } } },
				{ problem = "trees must map", value = { trees = { 5 } } },
				{ problem = "exclude must be a list", value = { exclude = { a = "b" } } },
				{ problem = "literals.share must be", value = { literals = { match = { "**" }, share = 45 } } },
				{ problem = "dates.match needs", value = { dates = {} } },
			}
			for _, case in cases do
				local ok, problem = pcall(BloatCheck.policy, case.value)
				expect(ok):toBe(false)
				expect(tostring(problem)):toContain(case.problem)
			end
		end)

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
