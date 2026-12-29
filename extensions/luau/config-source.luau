--!strict
local Impacted = require("./impacted-groups")
local PathText = require("./path-text")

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
	local cached = PathText.cached(read)
	return { read = cached, aliases = ConfigSource.aliases(cached(".config.luau") or "") }
end

return ConfigSource
