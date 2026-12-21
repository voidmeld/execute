--!strict

local Checks = require("@verify/src/checks")
local Finish = require("./lib/check-result")
local process = require("@std/process")

local USAGE =
	"usage: lute run <execute>/tools/check-comments.luau [--allow=<Luau pattern>]... [--license=<fragment>]... [--suffix=<.ext>]..."
local allowed = {
	"^%-%-!strict%s*$",
	"^%-%-!native%s*$",
	"^%-%-!optimize%s+[012]%s*$",
	"^%-%-%s*lute%-lint%-",
}
local fragments: { string }, suffixes: { string } = {}, {}
for index = 2, #process.args do
	local key, value = process.args[index]:match("^%-%-(%l+)=(.+)$")
	if key == "allow" and value then
		table.insert(allowed, value)
	elseif key == "license" and value then
		table.insert(fragments, value)
	elseif key == "suffix" and value then
		table.insert(suffixes, value)
	else
		error(USAGE, 0)
	end
end

Finish(
	"check-comments",
	Checks.comments({
		selection = { untracked = true, suffixes = if #suffixes > 0 then suffixes else { ".luau", ".lua" } },
		allowed = allowed,
		lineDirectives = true,
		licenseFragments = if #fragments > 0 then fragments else { "Copyright", "Permission is hereby granted" },
	})
)
