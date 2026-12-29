--!strict
local Ops = require("./ops-util")
local fs = require("@std/fs")

local LaneMarkers = {}
export type Directories = { claimed: string, landing: string }

function LaneMarkers.move(from: string, to: string, lane: string): boolean
	assert(lane:match(Ops.LANE_NAME), "invalid lane name")
	local marker = from .. "/" .. lane .. ".txt"
	local target = to .. "/" .. lane .. ".txt"
	if not fs.exists(marker) or fs.exists(target) then
		return false
	end
	fs.createDirectory(to, { makeParents = true })
	fs.move(marker, target)
	return true
end

function LaneMarkers.queued(directories: Directories, lane: string): boolean
	return LaneMarkers.move(directories.claimed, directories.landing, lane)
end

function LaneMarkers.returned(directories: Directories, lane: string): boolean
	return LaneMarkers.move(directories.landing, directories.claimed, lane)
end

return LaneMarkers
