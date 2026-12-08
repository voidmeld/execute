--!strict
local Impacted = require("./impacted-groups")

local ConfigSource = {}

function ConfigSource.aliases(text: string): { [string]: string }
	local block = text:match("aliases%s*=%s*(%b{})") or "{}"
	local aliases: { [string]: string } = {}
	for name, value in block:gmatch('([%w_]+)%s*=%s*"([^"]+)"') do
		if name and value and value:sub(1, 1) ~= "~" then
			aliases[name] = value
		end
	end
	return aliases
end

function ConfigSource.new(read: (path: string) -> string?): Impacted.Source
	local texts: { [string]: string } = {}
	local missing: { [string]: boolean } = {}
	local function cached(path: string): string?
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
	return { read = cached, aliases = ConfigSource.aliases(cached(".config.luau") or "") }
end

return ConfigSource
