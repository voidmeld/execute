--!strict
local Luau = require("@std/luau")
local fs = require("@std/fs")
local Files = require("./lib/ops-files")
local process = require("@std/process")
local Skills = require("./lib/package-skills")

local check = process.args[2] == "--check"
assert(#process.args == (if check then 2 else 1), "usage: lute run tools/package-skills.luau [--check]")
local store = (process.env.LOOM_HOME or tostring(process.homedir()) .. "/.loom") .. "/store"
local changed = Skills.sync(fs, Files.writeFile, Luau.loadModule("pkg.lock.luau", {}), store, check)
for _, path in changed do
	print((if check then "Stale" else "Updated") .. " package skill " .. path)
end
if check and #changed > 0 then
	error("run the package-skills install step to refresh the pointers", 0)
end
