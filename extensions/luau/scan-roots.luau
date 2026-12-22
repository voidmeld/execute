--!strict
local Impacted = require("./impacted-groups")

local ScanRoots = {}
local NAME = "%f[%w_]SCAN_ROOTS%f[^%w_]"

local function plain(root: string): boolean
	local padded = "/" .. root .. "/"
	return root:match("^[%w_.%-][%w_./%-]*$") ~= nil
		and not padded:find("//", 1, true)
		and not padded:find("/./", 1, true)
		and not padded:find("/../", 1, true)
end

function ScanRoots.declared(text: string): ({ string }?, string?)
	if not text:find(NAME) then
		return nil, nil
	end
	local block = text:match("%f[%w_]local%s+SCAN_ROOTS%s*=%s*(%b{})")
		or text:match("%f[%w_]local%s+SCAN_ROOTS%s*:[^=\n]+=%s*(%b{})")
	local rest = (block or "{}"):sub(2, -2)
	local roots: { string } = {}
	while rest:match("%S") do
		local _, root, after = rest:match("^%s*([\"'])([^\"']*)%1%s*(.*)$")
		if not root or not after or (after ~= "" and not after:match("^[,;]")) then
			return nil, "scan_roots_invalid"
		end
		table.insert(roots, root)
		rest = after:sub(2)
	end
	if #roots == 0 then
		return nil, "scan_roots_invalid"
	end
	for _, root in roots do
		if not plain(root) then
			return nil, "scan_root_invalid:" .. root
		end
	end
	return roots, nil
end

function ScanRoots.problem(text: string, scanners: { string }): string?
	local roots, problem = ScanRoots.declared(text)
	if roots or problem then
		return problem
	end
	for _, scanner in scanners do
		local name = scanner:gsub("%p", "%%%0")
		if text:find("%f[%w_]" .. name .. "%s*%(") then
			return "scan_roots_missing:" .. scanner
		end
	end
	return nil
end

function ScanRoots.links(read: (path: string) -> string?): Impacted.Links
	return function(path)
		local text = if path:match("%.luau?$") then read(path) else nil
		local roots, problem = ScanRoots.declared(text or "")
		assert(problem == nil, path .. ": " .. tostring(problem))
		local found: { string } = {}
		for _, root in roots or {} do
			table.insert(found, root)
			table.insert(found, root .. "/")
		end
		return found
	end
end

return ScanRoots
