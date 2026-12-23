--!strict

export type Result = { text: string, conflicts: number }
export type ThreeWay = (base: string, ours: string, theirs: string, width: number) -> string

local RowMerge = {}

local function key(line: string): string?
	if string.sub(line, 1, 1) ~= "|" then
		return nil
	end
	local cell = string.match(string.sub(line, 2), "^([^|]*)|")
	local trimmed = cell and string.match(cell, "^%s*(.-)%s*$")
	return if trimmed and trimmed ~= "" then trimmed else nil
end

type Index = { rows: { [string]: string }, order: { string } }

local function index(lines: { string }): Index?
	local byKey: { [string]: string } = {}
	local order: { string } = {}
	for _, line in lines do
		local id = key(line)
		if not id or byKey[id] then
			return nil
		end
		byKey[id] = line
		table.insert(order, id)
	end
	return { rows = byKey, order = order }
end

local function mergeRows(base: { string }, ours: { string }, theirs: { string }): { string }?
	local baseIndex, ourIndex, theirIndex = index(base), index(ours), index(theirs)
	if not baseIndex or not ourIndex or not theirIndex then
		return nil
	end
	local baseRows, ourRows, theirRows = baseIndex.rows, ourIndex.rows, theirIndex.rows
	local ourOrder, theirOrder = ourIndex.order, theirIndex.order
	local keep: { [string]: string } = {}
	local order: { string } = {}
	for _, id in ourOrder do
		local mine, theirsLine, original = ourRows[id], theirRows[id], baseRows[id]
		if mine == theirsLine or theirsLine == original then
			keep[id] = mine
		elseif mine == original then
			if theirsLine then
				keep[id] = theirsLine
			end
		else
			return nil
		end
		table.insert(order, id)
	end
	local insertedAfter: { [string]: { string } } = {}
	local lastAnchor = ""
	for _, id in theirOrder do
		if ourRows[id] then
			lastAnchor = id
		else
			local original = baseRows[id]
			if original and original ~= theirRows[id] then
				return nil
			end
			if not original then
				local bucket = insertedAfter[lastAnchor]
				if bucket == nil then
					bucket = { id }
					insertedAfter[lastAnchor] = bucket
				else
					table.insert(bucket, id)
				end
				keep[id] = theirRows[id]
			end
		end
	end
	local out: { string } = {}
	local leading = insertedAfter[""]
	if leading then
		for _, id in leading do
			table.insert(out, keep[id])
		end
	end
	for _, id in order do
		if keep[id] then
			table.insert(out, keep[id])
		end
		local bucket = insertedAfter[id]
		if bucket then
			for _, added in bucket do
				table.insert(out, keep[added])
			end
		end
	end
	return out
end

local function marker(width: number, character: string): string
	return string.rep(character, width)
end

local function startsWith(line: string, prefix: string): boolean
	if string.sub(line, 1, #prefix) ~= prefix then
		return false
	end
	local rest = string.sub(line, #prefix + 1, #prefix + 1)
	return rest == "" or rest == " "
end

function RowMerge.merge(base: string, ours: string, theirs: string, threeWay: ThreeWay): Result
	local width = 7
	for _, text in { base, ours, theirs } do
		for run in string.gmatch(text, "[<=>|]+") do
			width = math.max(width, #run + 1)
		end
	end
	local opening, middle, closing, divider =
		marker(width, "<"), marker(width, "|"), marker(width, ">"), marker(width, "=")
	local out: { string } = {}
	local conflicts = 0
	local section: "text" | "ours" | "base" | "theirs" = "text"
	local mine: { string } = {}
	local original: { string } = {}
	local other: { string } = {}
	for _, line in string.split(threeWay(base, ours, theirs, width), "\n") do
		if section == "text" then
			if startsWith(line, opening) then
				section, mine, original, other = "ours", {}, {}, {}
			else
				table.insert(out, line)
			end
		elseif section == "ours" and startsWith(line, middle) then
			section = "base"
		elseif section == "base" and line == divider then
			section = "theirs"
		elseif section == "theirs" and startsWith(line, closing) then
			local merged = mergeRows(original, mine, other)
			if merged then
				for _, row in merged do
					table.insert(out, row)
				end
			else
				conflicts += 1
				table.insert(out, opening .. " ours")
				table.move(mine, 1, #mine, #out + 1, out)
				table.insert(out, divider)
				table.move(other, 1, #other, #out + 1, out)
				table.insert(out, closing .. " theirs")
			end
			section = "text"
		else
			table.insert(if section == "ours" then mine elseif section == "base" then original else other, line)
		end
	end
	return { text = table.concat(out, "\n"), conflicts = conflicts }
end

return table.freeze(RowMerge)
