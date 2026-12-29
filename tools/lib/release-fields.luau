--!strict
local Fields = {}

function Fields.row(value: unknown): { [string]: unknown }
	local result: { [string]: unknown } = {}
	if type(value) == "table" then
		for name, entry in value do
			if type(name) == "string" then
				result[name] = entry
			end
		end
	end
	return result
end

function Fields.decimal(value: string): boolean
	return value:match("^[1-9]%d*$") ~= nil
end

function Fields.sha1(value: string): boolean
	return #value == 40 and value:match("^[0-9a-f]+$") ~= nil
end

function Fields.commit(value: string): boolean
	return Fields.sha1(value) or (#value == 64 and value:match("^[0-9a-f]+$") ~= nil)
end

return table.freeze(Fields)
