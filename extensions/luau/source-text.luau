--!strict

local SourceText = {}

export type Scan = {
	literals: { string },
	built: { string },
}

SourceText.HOLE = "\1"

local function quoted(text: string, start: number): (string, number, boolean, string)
	local quote = text:sub(start, start)
	local pieces: { string } = {}
	local from, cursor, filled, nested = start + 1, start + 1, false, ""
	while true do
		local stop = text:find(if quote == "`" then "[\\`{]" else "[\\\n" .. quote .. "]", cursor)
		local letter = if stop then text:sub(stop, stop) else ""
		if stop and letter == "\\" then
			cursor = stop + 2
		elseif stop and letter == "{" then
			local inner, after = text:match("^(%b{})()", stop)
			table.insert(pieces, text:sub(from, stop - 1))
			filled = true
			nested ..= " " .. (inner or "")
			from = tonumber(after) or #text + 1
			cursor = from
		else
			local last = stop or #text + 1
			table.insert(pieces, text:sub(from, last - 1))
			return (table.concat(pieces, SourceText.HOLE):gsub("\\(.)", "%1")), last + 1, filled, nested
		end
	end
end

function SourceText.scan(text: string): Scan
	local scan: Scan = { literals = {}, built = {} }
	local code: { string } = {}
	local strings: { { text: string, filled: boolean } } = {}
	local function push(value: string, filled: boolean)
		table.insert(strings, { text = value, filled = filled })
		table.insert(code, ('"%d"'):format(#strings))
	end
	local position = 1
	while true do
		local start = text:find("[\"'`%[%-]", position)
		table.insert(code, text:sub(position, (start or #text + 1) - 1))
		if not start then
			break
		end
		local comment = tonumber(text:match("^%-%-()", start))
		local level, body = text:match("^%[(=*)%[()", comment or start)
		if level then
			local first = tonumber(body) or start
			local close = "]" .. level .. "]"
			local found = text:find(close, first, true)
			local stop = found or #text + 1
			if not comment then
				push(text:sub(first, stop - 1), false)
			end
			position = stop + #close
		elseif comment then
			position = text:find("\n", start, true) or #text + 1
		elseif text:match("^[%[%-]", start) then
			table.insert(code, text:sub(start, start))
			position = start + 1
		else
			local value, after, filled, nested = quoted(text, start)
			push(value, filled)
			position = after
			if nested:find("[\"'`]") then
				local inner = SourceText.scan(nested)
				table.move(inner.literals, 1, #inner.literals, #scan.literals + 1, scan.literals)
				table.move(inner.built, 1, #inner.built, #scan.built + 1, scan.built)
			end
		end
	end

	local source = " " .. table.concat(code) .. " "
	local joined = 1
	while joined > 0 do
		source, joined = source:gsub('"%d+"%s*%.%.%s*"%d+"', function(pair: string): string
			local left, right = pair:match('^"(%d+)".-"(%d+)"$')
			local first, second = strings[tonumber(left) or 0], strings[tonumber(right) or 0]
			table.insert(strings, { text = first.text .. second.text, filled = first.filled or second.filled })
			return ('"%d"'):format(#strings)
		end)
	end
	for first, index, last in source:gmatch('()"(%d+)"()') do
		local entry = strings[tonumber(index) or 0]
		local start, stop = tonumber(first) or 1, tonumber(last) or 1
		local before, after = source:sub(math.max(1, start - 80), start - 1), source:sub(stop, stop + 40)
		local called = before:match("[^%w_.:]require%s*(%(?)%s*$")
		if called == "" or (called and after:match("^%s*%)")) then
			continue
		end
		local hole = SourceText.HOLE
		local whole = entry.text:gsub("%%[%d%.%-]*[%a*]", hole)
		if before:match("%.%.=?[%s(]*$") and not before:match("%.%.%.[%s(]*$") then
			whole = hole .. whole
		end
		if after:match("^[%s)]*%.%.") and not after:match("^[%s)]*%.%.%.") then
			whole ..= hole
		end
		if whole:find(hole, 1, true) and whole:find("/", 1, true) then
			table.insert(scan.built, whole)
		end
		if not entry.filled then
			table.insert(scan.literals, entry.text)
		end
	end
	return scan
end

return SourceText
