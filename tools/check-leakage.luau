--!strict

local Checks = require("@verify/src/checks")
local Finish = require("./lib/check-result")
local Policy = require("./checks-policy")
local process = require("@std/process")

local USAGE =
	"usage: lute run <execute>/tools/check-leakage.luau [--exclude=<path>]... [--allow=<path>=<literal>]... [--deny=<Luau pattern>=<why>]..."
local exclude: { [string]: boolean } = { [Policy.selfPath] = true, LICENSE = true }
local allowedLiterals: { [string]: { string } } = {}
local rules = table.clone(Policy.leakage)
for index = 2, #process.args do
	local key, value = process.args[index]:match("^%-%-(%l+)=(.+)$")
	if key == "exclude" and value then
		exclude[value] = true
	elseif key == "allow" and value and value:match("^(.+)=(.+)$") then
		local path, literal = value:match("^(.+)=(.+)$")
		local literals = allowedLiterals[assert(path)] or {}
		table.insert(literals, assert(literal))
		allowedLiterals[assert(path)] = literals
	elseif key == "deny" and value and value:match("^(.+)=(.+)$") then
		local pattern, why = value:match("^(.+)=(.+)$")
		table.insert(rules, { pattern = assert(pattern), why = assert(why) })
	else
		error(USAGE, 0)
	end
end

Finish(
	"check-leakage",
	Checks.leakage({
		suffixes = { ".luau", ".lua", ".md", ".json", ".toml", ".txt", ".yml", ".yaml" },
		exclude = exclude,
		rules = rules,
		allowedLiterals = allowedLiterals,
	})
)
