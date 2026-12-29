--!strict
local function cells(line: string): ({ string }, boolean)
	local out: { string } = {}
	local start = 2
	local escaped = false
	for index = 2, #line do
		local char = line:sub(index, index)
		if char == "|" and not escaped then
			local cell = line:sub(start, index - 1)
			table.insert(out, (cell:gsub("^%s*(.-)%s*$", "%1")))
			start = index + 1
		end
		escaped = char == "\\" and not escaped
	end
	return out, line:find("%S", start) == nil
end
local function lines(text: string): { string }
	local out: { string } = {}
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		table.insert(out, (line:gsub("\r$", "")))
	end
	return out
end
return { cells = cells, lines = lines }
