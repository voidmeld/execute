--!strict
local Ops = require("./ops-util")
local fs = require("@std/fs")
local Objectives = {}
local NAME = Ops.LANE_NAME
function Objectives.anchors(markdown: string): { [string]: boolean }
	local found: { [string]: boolean } = {}
	for anchor in markdown:gmatch('<a name="([^"]+)"') do
		found[anchor] = true
	end
	return found
end
function Objectives.successor(name: string, taken: (string) -> boolean): string
	local stem, suffix = name:match("^(.-)%-(%d+)$")
	local base = if stem and stem ~= "" then stem else name
	local count = if stem and stem ~= "" then assert(tonumber(suffix)) + 1 else 2
	while taken(("%s-%d"):format(base, count)) do
		count += 1
	end
	return ("%s-%d"):format(base, count)
end
function Objectives.instruction(objective: string, path: string, resource: string): string
	return table.concat({
		"",
		("This is a perpetual lane for objective `%s`."):format(objective),
		("Before your final report, write the follow-up brief to %s.tmp and rename it to %s."):format(path, path),
		("Keep this brief's %s, cap and objective lines and name the next most valuable work under the objective, based on what you found."):format(
			resource
		),
		"",
	}, "\n")
end
function Objectives.promote(
	next: string,
	queue: string,
	enqueued: (string) -> boolean,
	taken: (string) -> boolean,
	print: (string) -> ()
)
	if not fs.exists(next) then
		return
	end
	local names: { string } = {}
	for _, entry in fs.listDirectory(next) do
		local lane = entry.name:match("^(.*)%.txt$")
		if entry.type == "file" and lane and lane:match(NAME) and enqueued(lane) then
			table.insert(names, lane)
		end
	end
	table.sort(names)
	for _, lane in names do
		local successor = Objectives.successor(lane, function(candidate)
			return taken(candidate) or fs.exists(queue .. "/" .. candidate .. ".txt")
		end)
		fs.move(next .. "/" .. lane .. ".txt", queue .. "/" .. successor .. ".txt")
		print(successor .. "\tqueued after " .. lane)
	end
end
return Objectives
