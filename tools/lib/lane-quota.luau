--!strict
local function utcOffset(at: number): number
	local sign, hour, minute = os.date("%z", at):match("^([+-])(%d%d)(%d%d)$")
	return (if sign == "-" then -1 else 1) * (assert(tonumber(hour)) * 3600 + assert(tonumber(minute)) * 60)
end

local function printedReset(message: string, now: number): number?
	local epoch = message:match('resets?[_%s]?at["%s:=]+(%d+)')
	if epoch and #epoch == 10 then
		return tonumber(epoch)
	end
	local delay = message:match('retry%-after["%s:=]+(%d+)') or message:match('resets_in_seconds["%s:=]+(%d+)')
	if delay then
		return now + assert(tonumber(delay))
	end
	local amount, unit = message:match("try again in%s+([%d%.]+)%s*(%a+)")
	local units: { [string]: number } = {
		ms = 0.001,
		s = 1,
		second = 1,
		seconds = 1,
		m = 60,
		minute = 60,
		minutes = 60,
		h = 3600,
		hour = 3600,
		hours = 3600,
	}
	if amount and tonumber(amount) and unit and units[unit] then
		return now + math.ceil(assert(tonumber(amount)) * units[unit])
	end

	local hint = message:match("try again at%s+(.+)") or message:match('resets?[_%s]?at["%s:=]+(.+)')
	if not hint then
		return nil
	end
	local y, mo, d, h24, min, sec = hint:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)t(%d%d):(%d%d):(%d%d)%.?%d*z")
	if y then
		local stamp = os.time({
			year = assert(tonumber(y)),
			month = assert(tonumber(mo)),
			day = assert(tonumber(d)),
			hour = assert(tonumber(h24)),
			min = assert(tonumber(min)),
			sec = assert(tonumber(sec)),
		})
		return if stamp and os.date("!%Y-%m-%dt%H:%M:%S", stamp) == hint:sub(1, 19) then stamp else nil
	end
	local hour, minute, period = hint:match("(%d%d?):(%d%d)%s*([ap]m)")
	if not hour or not minute or not period then
		return nil
	end
	local h, m = assert(tonumber(hour)), assert(tonumber(minute))
	if h < 1 or h > 12 or m > 59 then
		return nil
	end
	local today = os.date("*t", now)
	local date = {
		year = today.year,
		month = today.month,
		day = today.day,
		hour = h % 12 + (if period == "pm" then 12 else 0),
		min = m,
		sec = 0,
	}
	local month, day, year = hint:match("^(%a+) (%d+)%a*, (%d%d%d%d)")
	if month and day and year then
		local months = { "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec" }
		local index = table.find(months, month)
		if not index then
			return nil
		end
		date.year, date.month, date.day = assert(tonumber(year)), index, assert(tonumber(day))
	elseif not hint:match("^%d%d?:") then
		return nil
	end

	local wall = os.time({
		year = date.year,
		month = date.month,
		day = date.day,
		hour = date.hour,
		min = date.min,
		sec = date.sec,
	})
	if not wall or os.date("!*t", wall).day ~= date.day then
		return nil
	end
	local reset = wall - utcOffset(wall - utcOffset(now))
	if not month and reset + 60 <= now then
		return wall + 86400 - utcOffset(reset + 86400)
	end
	return reset
end

return function(signals: { string }, ignored: { string }, retrySeconds: number): (string, number) -> number?
	return function(tail: string, now: number): number?
		local message = ""
		for raw in tail:gmatch("[^\r\n]+") do
			local line = raw:lower():gsub("\27%[[%d;]*m", ""):match("^%s*(.-)%s*$") or ""
			local skip = line == ""
			for _, pattern in ignored do
				skip = skip or line:match(pattern) ~= nil
			end
			if skip then
				continue
			end
			if line:match("^try again") or line:match("^reset") or line:match("^retry%-after") then
				message ..= " " .. line
			else
				message = line
			end
		end
		local diagnostic = message:gsub("[_%-]", " ")
		if diagnostic:find("disk quota", 1, true) then
			return nil
		end
		for _, signal in signals do
			if diagnostic:match(signal) then
				return printedReset(message, now) or now + retrySeconds
			end
		end
		return nil
	end
end
