--!strict

export type Ended = {
	read exitcode: number,
	read ok: boolean?,
	read signal: string?,
	read timedOut: boolean?,
}

return function(result: Ended): number
	if result.exitcode ~= 0 then
		return result.exitcode
	elseif result.timedOut then
		return 124
	end
	local signal = tonumber(result.signal or "")
	if signal then
		return 128 + signal
	end
	return if result.ok == false then 1 else 0
end
