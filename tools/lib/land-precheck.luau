--!strict
local Runner = require("./check-runner")
local Slots = require("./ops-slots")
local task = require("@std/task")

return function(pool: Slots.Pool, names: { string }, check: (string, Runner.Alone) -> (), fail: (string, string) -> ())
	Slots.withRun(pool.directory, true, pool.limit, function(reserve)
		local pending = #names
		local reportProblem: string? = nil
		local function worker(name: string)
			local ok, problem = pcall(function()
				local ticket = reserve("precheck")
				local function alone(work: () -> Runner.Result): Runner.Result
					Slots.release(pool.directory, ticket)
					ticket = ""
					local held: { string } = {}
					local ran, result = pcall(function()
						for index = 1, pool.limit do
							table.insert(held, reserve("retry", index))
						end
						return work()
					end)
					ticket = table.remove(held) or ""
					for _, other in held do
						Slots.release(pool.directory, other)
					end
					if not ran then
						error(result, 0)
					end
					return result
				end
				local passed, detail = pcall(check, name, alone)
				if ticket ~= "" then
					Slots.release(pool.directory, ticket)
				end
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
		end
		for _, name in names do
			task.spawn(worker, name)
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
