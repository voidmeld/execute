--!strict
local function wallTime(date: typeof(os.date("*t", 0))): number
	return os.time({
		year = date.year,
		month = date.month,
		day = date.day,
		hour = date.hour,
		min = date.min,
		sec = date.sec,
	})
end

local function printedReset(message: string, now: number): number?
	local epoch = message:match('resets?_?at["%s:=]+(%d+)')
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

	local hint = message:match("try again at%s+(.+)") or message:match("resets? at%s+(.+)")
	if not hint then
		return nil
	end
	local hour, minute, period = hint:match("(%d%d?):(%d%d)%s*([ap]m)")
	if not hour or not minute or not period then
		return nil
	end
	local h, m = assert(tonumber(hour)), assert(tonumber(minute))
	if h < 1 or h > 12 or m > 59 then
		return nil
	end
	local date = os.date("*t", now)
	date.hour, date.min, date.sec = h % 12 + (if period == "pm" then 12 else 0), m, 0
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

	local wall = wallTime(date)
	local reset = wall + now - wallTime(os.date("*t", now))
	reset += wall - wallTime(os.date("*t", reset))
	if not month and reset < now then
		return reset + 86400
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
