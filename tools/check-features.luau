--!strict

local Checklist = require("./lib/checklist")
local Host = require("./lib/checklist-host")
local process = require("@std/process")

local usage =
	"usage: check-features.luau [--id=<lua pattern>] [--acceptance=<header>] [--check=<header>] [--path=<header>]... <ledger> <feature file or directory/>..."
local defaults = Checklist.FEATURE_COLUMNS
local columns: Checklist.FeatureColumns =
	{ id = defaults.id, acceptance = defaults.acceptance, check = defaults.check, paths = {} }
local files: { string } = {}
local words: { string } = { "lute", "run" }
for index, argument in process.args do
	table.insert(words, if argument:find("[^%w_%.%-/=@]") then "'" .. argument .. "'" else argument)
	local name, value = argument:match("^%-%-(%a+)=(.+)$")
	if name == "id" and value then
		columns.id = value
	elseif name == "acceptance" and value then
		columns.acceptance = value
	elseif name == "check" and value then
		columns.check = value
	elseif name == "path" and value then
		table.insert(columns.paths, value)
	elseif index > 1 then
		assert(not argument:match("^%-%-"), usage)
		table.insert(files, argument)
	end
end
assert(#files >= 2, usage)
if #columns.paths == 0 then
	columns.paths = defaults.paths
end
local ledger = assert(table.remove(files, 1), usage)
process.exit(Host.features(ledger, files, columns, table.concat(words, " ")))
