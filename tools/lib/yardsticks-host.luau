--!strict
local anchors = require("./markdown-anchors")
type Read = (string) -> string?
export type Config = {
	map: string?,
	ledgers: { string }?,
	sources: { string }?,
	shelfRoot: (string) -> string?,
	requireShelf: boolean?,
}
local Markdown = require("./checklist-table")
local function rows(text: string, visit: ({ string }) -> ())
	for line in text:gmatch("[^\r\n]+") do
		if line:sub(1, 1) == "|" then
			visit((Markdown.cells(line)))
		end
	end
end
return function(read: Read, config: Config): { string }
	local path = config.map or "YARDSTICKS.md"
	local text = assert(read(path), path .. " is missing")
	local shelf = assert(text:match("Shelf: `([%w%-]+)`"), path .. " must name its shelf")
	local root = config.shelfRoot(shelf)
	local errors: { string } = {}
	local function problem(message: string)
		table.insert(errors, path .. ": " .. message)
	end
	local known: { [string]: boolean } = {}
	for _, ledger in config.ledgers or { "ACCEPTANCE.md" } do
		rows(assert(read(ledger), ledger .. " is missing"), function(row)
			if #row >= 5 and row[1]:match("^[%u%d%-]+%-%d+$") then
				if known[row[1]] then
					problem(row[1] .. " repeated in ledger")
				end
				known[row[1]] = true
			end
		end)
	end
	local codes: { [string]: boolean } = {}
	if root then
		for _, source in config.sources or { "acceptance-matrix.md" } do
			rows(read(root .. "/" .. source) or "", function(row)
				local code = #row >= 3 and row[1]:gsub("[*`]", ""):match("^[%w%-]+")
				if code then
					codes[code] = true
				end
			end)
		end
	elseif config.requireShelf then
		problem(shelf .. " is not checked out")
	end
	local headings: { [string]: { [string]: boolean } } = {}
	local function exists(name: string): boolean
		local file, anchor = name:match("^([%w_%-/]+%.md)#?(.*)$")
		if not file or not root then
			return codes[name] == true
		end
		local index = headings[file]
		if not index then
			local content = read(assert(root) .. "/" .. file)
			if not content or anchor == "" then
				return content ~= nil
			end
			index = anchors(content)
			headings[file] = index
		end
		return anchor == "" or index[assert(anchor):lower()] == true
	end
	local mapped: { [string]: boolean } = {}
	rows(text, function(row)
		if #row ~= 2 or row[1] == "Yardstick" or row[1]:match("^:?%-+") then
			return
		end
		local name = row[1]:gsub("`", "")
		local plain = name == "Just has to work"
		if not plain and root and not exists(name) then
			problem(name .. " does not exist in " .. shelf)
		end
		local found = false
		for id in row[2]:gmatch("[%u%d%-]+%-%d+") do
			found = true
			if not known[id] then
				problem(id .. " is not an acceptance row")
			end
			if mapped[id] ~= nil and (mapped[id] or plain) then
				problem(id .. " conflicting or duplicate plain mapping")
			end
			mapped[id] = plain
		end
		if not found and not plain then
			problem(name .. " lists no row")
		end
	end)
	for id in known do
		if mapped[id] == nil then
			problem(id .. " has no mapping")
		end
	end
	table.sort(errors)
	return errors
end
