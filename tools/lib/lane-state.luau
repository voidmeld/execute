--!strict
local fs = require("@std/fs")
local LaneState = {}
function LaneState.names(directory: string, pattern: string?): { string }
	local names: { string } = {}
	if fs.exists(directory) then
		for _, entry in fs.listDirectory(directory) do
			local name = entry.name:match("^(.*)%.txt$")
			if entry.type == "file" and name and name:match(pattern or "") then
				table.insert(names, name)
			end
		end
	end
	table.sort(names)
	return names
end
return LaneState
