--!strict
local fs = require("@std/fs")
local process = require("@std/process")
local Host = require("./test-host")
local spec = require("./spec")
local RowMerge = require("./lib/row-merge")
local function sh(cwd: string, command: { string }): process.ProcessResult
	return process.run(command, { cwd = cwd })
end
local function table3(rows: { string }): string
	return table.concat(
		{ "# Title", "", "| ID | Need | Status |", "| --- | --- | --- |", table.concat(rows, "\n"), "", "Tail." },
		"\n"
	) .. "\n"
end
local function merged(root: string, base: string, ours: string, theirs: string): RowMerge.Result
	return RowMerge.merge(base, ours, theirs, function(baseText, ourText, theirText, width)
		fs.writeStringToFile(root .. "/base", baseText)
		fs.writeStringToFile(root .. "/ours", ourText)
		fs.writeStringToFile(root .. "/theirs", theirText)
		local result = sh(root, {
			"git",
			"merge-file",
			"--stdout",
			"--diff3",
			"--marker-size=" .. width,
			"ours",
			"base",
			"theirs",
		})
		assert(result.exitcode <= 127, result.stderr)
		return result.stdout
	end)
end
local A1, A2, A3 = "| A-1 | one | pass |", "| A-2 | two | fail |", "| A-3 | three | fail |"
return spec(function(_, expect, describe, inDirectory)
	describe("row-keyed table merge", function()
		inDirectory("merges edits to different adjacent rows", "rows", function(root)
			local result = merged(
				root,
				table3({ A1, A2, A3 }),
				table3({ "| A-1 | one | fail |", A2, A3 }),
				table3({ A1, "| A-2 | two | pass |", A3 })
			)
			expect(result.conflicts):toBe(0)
			expect(result.text):toBe(table3({ "| A-1 | one | fail |", "| A-2 | two | pass |", A3 }))
		end)
		inDirectory("keeps a row changed on both sides as a conflict", "rows", function(root)
			local result = merged(
				root,
				table3({ A1, A2 }),
				table3({ "| A-1 | one | fail |", A2 }),
				table3({ "| A-1 | one | partial |", A2 })
			)
			expect(result.conflicts):toBe(1)
			expect(result.text):toBe(table.concat({
				"# Title",
				"",
				"| ID | Need | Status |",
				"| --- | --- | --- |",
				"<<<<<<< ours",
				"| A-1 | one | fail |",
				"=======",
				"| A-1 | one | partial |",
				">>>>>>> theirs",
				"| A-2 | two | fail |",
				"",
				"Tail.",
			}, "\n") .. "\n")
		end)
		inDirectory("takes identical edits once", "rows", function(root)
			local same = table3({ "| A-1 | one | fail |", A2 })
			expect(merged(root, table3({ A1, A2 }), same, same).text):toBe(same)
		end)
		inDirectory("merges an added row beside a changed row", "rows", function(root)
			local result = merged(
				root,
				table3({ A1, A2 }),
				table3({ A1, A2, "| A-3 | three | fail |" }),
				table3({ "| A-1 | one | fail |", A2 })
			)
			expect(result.conflicts):toBe(0)
			expect(result.text):toBe(table3({ "| A-1 | one | fail |", A2, A3 }))
		end)
		inDirectory("merges a removed row beside a changed row", "rows", function(root)
			local result =
				merged(root, table3({ A1, A2, A3 }), table3({ A1, A3 }), table3({ A1, A2, "| A-3 | three | pass |" }))
			expect(result.conflicts):toBe(0)
			expect(result.text):toBe(table3({ A1, "| A-3 | three | pass |" }))
		end)
		inDirectory("conflicts when one side removes a row the other changed", "rows", function(root)
			local result = merged(root, table3({ A1, A2 }), table3({ A1 }), table3({ A1, "| A-2 | two | pass |" }))
			expect(result.conflicts):toBe(1)
		end)
		inDirectory("merges non-table text as git does", "rows", function(root)
			local result = merged(root, "a\nb\nc\nd\ne\n", "A\nb\nc\nd\ne\n", "a\nb\nc\nd\nE\n")
			expect(result.conflicts):toBe(0)
			expect(result.text):toBe("A\nb\nc\nd\nE\n")
			local clash = merged(root, "a\nb\n", "x\nb\n", "y\nb\n")
			expect(clash.conflicts):toBe(1)
			expect(clash.text):toBe("<<<<<<< ours\nx\n=======\ny\n>>>>>>> theirs\nb\n")
		end)
	end)
	describe("merge-rows driver", function()
		inDirectory("lets git merge different rows and stop on the same row", "rows", function(root)
			local repo = root .. "/repo"
			local tool = tostring(process.cwd()) .. "/tools/merge-rows.luau"
			local git = Host.author(process.run)
			local function edit(branch: string, rows: { string })
				git(repo, "checkout", "-q", "-b", branch, "main")
				fs.writeStringToFile(repo .. "/t.md", table3(rows))
				git(repo, "commit", "-q", "-am", branch)
			end
			fs.createDirectory(repo)
			git(repo, "init", "-q", "-b", "main")
			fs.writeStringToFile(repo .. "/.gitattributes", "*.md merge=rows\n")
			fs.writeStringToFile(repo .. "/rokit.toml", fs.readFileToString("rokit.toml"))
			fs.writeStringToFile(repo .. "/t.md", table3({ A1, A2, A3 }))
			git(repo, "config", "merge.rows.driver", "lute run " .. tool .. " %O %A %B %P")
			git(repo, "config", "user.name", "Fixture")
			git(repo, "config", "user.email", "fixture@example.invalid")
			git(repo, "add", "-A")
			git(repo, "commit", "-q", "-m", "base")
			edit("one", { "| A-1 | one | fail |", A2, A3 })
			edit("two", { A1, "| A-2 | two | pass |", A3 })
			edit("three", { "| A-1 | one | partial |", A2, A3 })
			git(repo, "checkout", "-q", "two")
			expect(sh(repo, { "git", "rebase", "one" }).ok):toBe(true)
			expect(fs.readFileToString(repo .. "/t.md")):toBe(
				table3({ "| A-1 | one | fail |", "| A-2 | two | pass |", A3 })
			)
			git(repo, "checkout", "-q", "three")
			expect(sh(repo, { "git", "rebase", "one" }).ok):toBe(false)
			expect(string.find(fs.readFileToString(repo .. "/t.md"), "<<<<<<<", 1, true) ~= nil):toBe(true)
			git(repo, "rebase", "--abort")
		end)
	end)
end)
