--!strict

export type Ended = {
	read exitcode: number,
	read ok: boolean?,
	read signal: string?,
	read timedOut: boolean?,
}

local TIMED_OUT = 124
local CommandResult = {}

function CommandResult.code(result: Ended): number
	if result.timedOut then
		return TIMED_OUT
	end
	if result.signal then
		return 128 + (tonumber(result.signal) or 0)
	end
	return if result.ok == false and result.exitcode == 0 then 1 else result.exitcode
end

function CommandResult.passed(result: Ended): boolean
	return CommandResult.code(result) == 0
end

function CommandResult.timedOut(result: Ended): boolean
	return CommandResult.code(result) == TIMED_OUT
end

function CommandResult.interruption(result: Ended): string?
	if result.timedOut then
		return "timed out"
	end
	return if result.signal then "ended by signal " .. result.signal else nil
end

function CommandResult.settle<T>(result: T & Ended): T
	local settled = table.clone(result)
	local code = CommandResult.code(result)
	rawset(settled, "exitcode", code)
	if result.ok ~= nil then
		rawset(settled, "ok", code == 0)
	end
	return settled
end

return CommandResult
