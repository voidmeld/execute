--!strict

local fs = require("@std/fs")
local process = require("@std/process")
local Scaffold = require("./lib/product-scaffold")

local usage =
	"usage: lute run <execute>/tools/scaffold-product.luau <directory> [--execute=<tag or commit>] [--roblox-ecosystem]"
local script, target = process.args[1], process.args[2]
assert(target and target ~= "" and not target:match("^%-%-"), usage)
local root = script:match("^(.*)/tools/scaffold%-product%.luau$") or "."
local rev, ecosystem = nil, false
for i = 3, #process.args do
	local arg = process.args[i]
	if arg == "--roblox-ecosystem" and not ecosystem then
		ecosystem = true
	else
		assert(not rev, usage)
		rev = assert(arg:match("^%-%-execute=(.+)$"), usage)
	end
end
rev = rev or root:match("execute@([^/]+)$")
local files = Scaffold.plan(assert(rev, usage), function(path)
	return fs.readFileToString(root .. "/" .. path)
end, ecosystem)
local kept = Scaffold.write(files, {
	exists = function(path)
		return fs.exists(target .. "/" .. path)
	end,
	write = function(path, text)
		local full = target .. "/" .. path
		fs.createDirectory(assert(full:match("^(.*)/")), { makeParents = true })
		local file = fs.open(full, "x")
		fs.write(file, text)
		fs.close(file)
		print("wrote " .. path)
	end,
})
for _, path in kept do
	print("kept " .. path .. " (merge manually)")
end
print("In the product root, fill the brackets and run rokit install, lute setup and lute pkg install --vendor.")
print("Run lute run .lpm/execute@" .. rev .. "/tools/package-skills.luau")
print("In a Git checkout, run git add -A and lute run tools/check.luau")
if ecosystem then
	print("The check fetches the pinned Roblox type definitions once; docs/PLACE.md maps the starter")
end
print("With origin/main fetched, run lute run tools/burndown.luau and lute run tools/seat.luau")
print("The product starts in solo mode: run lute run tools/lanes.luau mode")
