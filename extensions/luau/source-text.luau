--!strict

local SourceText = {}

export type Scan = {
	literals: { string },
	texts: { string },
}

SourceText.HOLE = "\1"

local QUOTES = "[\"'`]"
local ESCAPES: { [string]: string } = { n = "\n", r = "\n", t = "\t" }
local JOINS = { "", "[%w_%.:]+%s*%.%.%s*", '[%w_%.:]+%([^()"]*%)%s*%.%.%s*' }

local function escaped(sequence: string): string
	local letter = sequence:sub(1, 1)
	local digits = if letter == "x"
		then sequence:match("^x(%x%x)")
		elseif letter == "u" then sequence:match("^u{(%x+)}")
		else sequence:match("^%d%d?%d?")
	local code = if digits then tonumber(digits, if letter:find("%d") then 10 else 16) else nil
	if digits and code then
		local rest = sequence:sub(#digits + (if letter == "u" then 4 elseif letter == "x" then 2 else 1))
		local character = if letter == "u" and code <= 0x10FFFF then utf8.char(code) else string.char(code % 256)
		return character .. rest
	end
	return (ESCAPES[letter] or letter) .. sequence:sub(2)
end

local function block(text: string, start: number): (number?, string?)
	local comment = tonumber(text:match("^%-%-()", start))
	local level, body = text:match("^%[(=*)%[()", comment or start)
	if level then
		local first = tonumber(body) or start
		local close = "]" .. level .. "]"
		local stop = text:find(close, first, true) or #text + 1
		return stop + #close, if comment then nil else text:sub(first, stop - 1)
	elseif comment then
		return text:find("\n", start, true) or #text + 1, nil
	end
	return nil, nil
end

local quoted: (text: string, start: number) -> (string, number, boolean, string)

local function expression(text: string, start: number): number
	local depth, position = 0, start
	repeat
		local at = text:find("[{}\"'`%[%-]", position)
		if not at then
			return #text + 1
		end
		local letter = text:sub(at, at)
		if letter:find(QUOTES) then
			position = select(2, quoted(text, at))
		else
			position = block(text, at) or at + 1
			depth += if letter == "{" then 1 elseif letter == "}" then -1 else 0
		end
	until depth == 0
	return position
end

function quoted(text: string, start: number): (string, number, boolean, string)
	local quote = text:sub(start, start)
	local pieces: { string } = {}
	local nested: { string }? = nil
	local from, cursor, filled = start + 1, start + 1, false
	while true do
		local stop = text:find(if quote == "`" then "[\\`{]" else "[\\\n" .. quote .. "]", cursor)
		local letter = if stop then text:sub(stop, stop) else ""
		if stop and letter == "\\" then
			cursor = stop + 2
		elseif stop and letter == "{" then
			table.insert(pieces, text:sub(from, stop - 1))
			filled = true
			from = expression(text, stop)
			if nested == nil then
				nested = { text:sub(stop, from - 1) }
			else
				table.insert(nested, text:sub(stop, from - 1))
			end
			cursor = from
		else
			local last = stop or #text + 1
			table.insert(pieces, text:sub(from, last - 1))
			local value = table.concat(pieces, SourceText.HOLE)
			return if value:find("\\", 1, true) then (value:gsub("\\(.[%x{}]*)", escaped)) else value,
				last + 1,
				filled,
				if nested then table.concat(nested, " ") else ""
		end
	end
end

function SourceText.scan(text: string): Scan
	local scan: Scan = { literals = {}, texts = {} }
	local code: { string } = {}
	local strings: { { text: string, filled: boolean } } = {}
	local function push(value: string, filled: boolean)
		table.insert(strings, { text = value, filled = filled })
		table.insert(code, ('"%d"'):format(#strings))
	end
	local position, from = 1, 1
	while true do
		local start = text:find("[\"'`%[%-]", position)
		if not start then
			break
		end
		local letter = text:byte(start)
		local after, value, filled, nested
		if letter == 91 or letter == 45 then
			after, value = block(text, start)
			filled = false
		else
			value, after, filled, nested = quoted(text, start)
		end
		if after then
			table.insert(code, text:sub(from, start - 1))
			if value then
				push(value, filled)
			end
			position, from = after, after
			if nested and nested:find(QUOTES) then
				local inner = SourceText.scan(nested)
				table.move(inner.literals, 1, #inner.literals, #scan.literals + 1, scan.literals)
				table.move(inner.texts, 1, #inner.texts, #scan.texts + 1, scan.texts)
			end
		else
			position = start + 1
		end
	end
	table.insert(code, text:sub(from))

	local source = " " .. table.concat(code) .. " "
	local function fold(pair: string): string
		local left, right = pair:match('^"(%d+)".-"(%d+)"$')
		local first, second = strings[tonumber(left) or 0], strings[tonumber(right) or 0]
		local whole = { text = first.text .. second.text, filled = first.filled or second.filled }
		if not pair:find('^"%d+"%s*%.%.%s*"') then
			whole = { text = first.text .. SourceText.HOLE .. second.text, filled = true }
			if not first.filled then
				table.insert(scan.literals, first.text)
			end
			if not second.filled then
				table.insert(scan.literals, second.text)
			end
		end
		table.insert(strings, whole)
		return ('"%d"'):format(#strings)
	end
	for _, between in if source:find('"%s*%.%.') then JOINS else {} do
		local joined = 1
		while joined > 0 do
			source, joined = source:gsub('"%d+"%s*%.%.%s*' .. between .. '"%d+"', fold)
		end
	end
	for first, index, last in source:gmatch('()"(%d+)"()') do
		local entry = strings[tonumber(index) or 0]
		local start, stop = tonumber(first) or 1, tonumber(last) or 1
		local before, after = source:sub(math.max(1, start - 80), start - 1):reverse(), source:sub(stop, stop + 40)
		local called = before:match("^%s*(%(?)%s*eriuqer[^%w_.:]")
		if called == "" or (called and after:match("^%s*%)")) then
			continue
		end
		local hole = SourceText.HOLE
		local whole = entry.text
		if whole:find("[%%$]") then
			whole = whole:gsub("%%[%d%.%-]*[%a*]", hole):gsub("%$[%w_]+", hole)
		end
		if before:match("^[%s(]*=?%.%.") and not before:match("^[%s(]*%.%.%.") then
			whole = hole .. whole
		end
		if after:match("^[%s)]*%.%.") and not after:match("^[%s)]*%.%.%.") then
			whole ..= hole
		end
		table.insert(scan.texts, whole)
		if not entry.filled then
			table.insert(scan.literals, entry.text)
		end
	end
	return scan
end

return SourceText
