--!strict

local Checks = require("@verify/src/checks")
local Finish = require("./lib/check-result")
local process = require("@std/process")
local Ops = require("./lib/ops-util")

local USAGE =
	"usage: lute run <execute>/tools/check-comments.luau [--allow=<Luau pattern>]... [--license=<fragment>]... [--suffix=<.ext>]..."
local allowed = {
	"^%-%-!strict%s*$",
	"^%-%-!native%s*$",
	"^%-%-!optimize%s+[012]%s*$",
	"^%-%-%s*lute%-lint%-",
}
local fragments: { string }, suffixes: { string } = {}, {}
for key, value in Ops.flags(process.args, USAGE, { allow = true, license = true, suffix = true }) do
	if key == "allow" then
		table.insert(allowed, value)
	elseif key == "license" then
		table.insert(fragments, value)
	else
		table.insert(suffixes, value)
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
