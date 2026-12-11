--!strict
local Slots = require("./ops-slots")
local task = require("@std/task")

return function(pool: Slots.Pool, names: { string }, check: (string) -> (), fail: (string, string) -> ())
	Slots.withRun(pool.directory, true, pool.limit, function(reserve)
		local pending = #names
		local reportProblem: string? = nil
		for _, name in names do
			task.spawn(function()
				local ok, problem = pcall(function()
					local ticket = reserve("precheck")
					local passed, detail = pcall(check, name)
					Slots.release(pool.directory, ticket)
					if not passed then
						error(detail, 0)
					end
				end)
				if not ok then
					local reported, detail = pcall(fail, name, tostring(problem))
					if not reported then
						reportProblem = tostring(detail)
					end
				end
				pending -= 1
			end)
		end
		while pending > 0 do
			task.wait(0.05)
		end
		if reportProblem then
			error(reportProblem, 0)
		end
		return true
	end, pool.identity)
end
