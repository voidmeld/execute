--!strict
local function slug(text: string): string
	text = string.lower(text)
	text = string.gsub(text, "<[^>]*>", "")
	text = string.gsub(text, "[`*_~]", "")
	text = string.gsub(text, "[^%w%s%-_]", "")
	return (string.gsub(text, "%s", "-"))
end

local function explicit(line: string, found: { [string]: boolean })
	local prose = line:gsub("`[^`]*`", ""):gsub("<!%-%-.-%-%->", "")
	for attributes in prose:gmatch("<[aA](%s[^>]*)>") do
		for name, quote, value in attributes:gmatch("%s(%a+)%s*=%s*([\"'])(.-)%2") do
			local attribute = name:lower()
			if quote and value and value ~= "" and (attribute == "id" or attribute == "name") then
				found[value:lower()] = true
			end
		end
	end
end

return function(text: string): { [string]: boolean }
	local found: { [string]: boolean } = {}
	local used: { [string]: number } = {}
	local fenced = false
	for line in string.gmatch(text .. "\n", "([^\r\n]*)\r?\n") do
		if string.match(line, "^%s*```") or string.match(line, "^%s*~~~") then
			fenced = not fenced
		elseif not fenced then
			explicit(line, found)
			local heading = string.match(line, "^%s*#+%s+(.+)%s*$")
			if heading ~= nil then
				heading = string.gsub(heading, "%s+#+%s*$", "")
				local base = slug(heading)
				local count = used[base] or 0
				used[base] = count + 1
				found[if count == 0 then base else base .. "-" .. tostring(count)] = true
			end
		end
	end
	return found
end
