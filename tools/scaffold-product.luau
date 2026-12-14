--!strict

local fs = require("@std/fs")
local process = require("@std/process")
local Scaffold = require("./lib/product-scaffold")

local usage = "usage: lute run <execute>/tools/scaffold-product.luau <directory> [--execute=<tag or commit>]"
local script, target = process.args[1], process.args[2]
assert(target and target ~= "" and not target:match("^%-%-") and #process.args <= 3, usage)
local root = script:match("^(.*)/tools/scaffold%-product%.luau$") or "."
local rev = if process.args[3] then process.args[3]:match("^%-%-execute=(.+)$") else root:match("execute@([^/]+)$")
local files = Scaffold.plan(assert(rev, usage), function(path)
	return fs.readFileToString(root .. "/" .. path)
end)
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
print("In a Git checkout, run lute run tools/check.luau")
print("With origin/main fetched, run lute run tools/burndown.luau and lute run tools/seat.luau")
print("The product starts in solo mode: run lute run tools/lanes.luau mode")
