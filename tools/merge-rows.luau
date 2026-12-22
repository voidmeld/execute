--!strict

local fs = require("@std/fs")
local process = require("@std/process")
local RowMerge = require("./lib/row-merge")
local Command = require("./lib/command-result")

local base, ours, theirs, path = process.args[2], process.args[3], process.args[4], process.args[5]
if not (base and ours and theirs) then
	print("usage: lute run tools/merge-rows.luau <base> <ours> <theirs> [<path>]")
	print("git passes these as %O %A %B %P; ours is overwritten with the merge")
	process.exit(2)
end

local function threeWay(baseText: string, ourText: string, theirText: string, width: number): string
	local scratch = ours .. ".rows"
	fs.createDirectory(scratch)
	fs.writeStringToFile(scratch .. "/base", baseText)
	fs.writeStringToFile(scratch .. "/ours", ourText)
	fs.writeStringToFile(scratch .. "/theirs", theirText)
	local result = process.run({
		"git",
		"merge-file",
		"--stdout",
		"--diff3",
		"--marker-size=" .. width,
		scratch .. "/ours",
		scratch .. "/base",
		scratch .. "/theirs",
	})
	fs.removeDirectory(scratch, { recursive = true })
	assert(Command.code(result) <= 127, "git merge-file did not finish: " .. result.stderr)
	return result.stdout
end

local merged =
	RowMerge.merge(fs.readFileToString(base), fs.readFileToString(ours), fs.readFileToString(theirs), threeWay)
fs.writeStringToFile(ours, merged.text)
if merged.conflicts > 0 then
	print(
		("merge-rows: %d hunk(s) in %s changed the same row or other text on both sides; resolve the markers, git add the file, then continue"):format(
			merged.conflicts,
			path or ours
		)
	)
	process.exit(1)
end
