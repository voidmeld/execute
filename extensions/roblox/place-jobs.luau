--!strict

local task = require("@std/task")
local PlaceJobs = {}

export type Result<T> = { ok: true, value: T } | { ok: false, reason: string }

function PlaceJobs.run<P, T>(places: { P }, limit: number, work: (P) -> T): { Result<T> }
	assert(limit >= 1 and limit < math.huge and limit == math.floor(limit), "invalid worker limit")
	local results: { Result<T> } = {}
	local nextIndex, remaining = 1, math.min(limit, #places)
	for _ = 1, remaining do
		task.spawn(function()
			while nextIndex <= #places do
				local index = nextIndex
				nextIndex += 1
				local ok, value = pcall(work, places[index])
				if ok then
					results[index] = { ok = true, value = value }
				else
					results[index] = { ok = false, reason = tostring(value) }
				end
			end
			remaining -= 1
		end)
	end
	while remaining > 0 do
		task.wait(0.01)
	end
	return results
end

return table.freeze(PlaceJobs)
