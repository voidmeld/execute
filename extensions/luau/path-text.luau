--!strict
local PathText = {}
function PathText.normalize(path: string): string?
	local parts: { string } = {}
	for part in path:gmatch("[^/]+") do
		if part == ".." then
			if #parts == 0 then
				return nil
			end
			table.remove(parts)
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return table.concat(parts, "/")
end
function PathText.parent(path: string): string
	return path:match("^(.*)/[^/]*$") or ""
end
function PathText.set(paths: { string }): { [string]: boolean }
	local found: { [string]: boolean } = {}
	for _, path in paths do
		found[path] = true
	end
	return found
end
function PathText.cached(read: (path: string) -> string?): (path: string) -> string?
	local texts: { [string]: string } = {}
	local missing: { [string]: boolean } = {}
	return function(path: string): string?
		if missing[path] then
			return nil
		end
		local text = texts[path]
		if text == nil then
			text = read(path)
			if text == nil then
				missing[path] = true
				return nil
			end
			texts[path] = text
		end
		return text
	end
end
return PathText
