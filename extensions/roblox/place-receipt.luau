--!strict

local json = require("@std/json")
local Evidence = require("./place-evidence")

type Row = json.Object
export type Contract = {
	name: string,
	target: string,
	universeId: string,
	placeId: string,
	validate: (Row, { [string]: boolean }) -> boolean,
}

local baseFields = {
	contract = true,
	status = true,
	target = true,
	commit = true,
	universeId = true,
	placeId = true,
	attempt = true,
}

local publishedFields = { "placeVersionId", "openCloudPreflight", "publishResponse", "prePublishIdentity", "readback" }

local function decode(bytes: string?, contract: Contract): (Row?, string?)
	if bytes == nil then
		return nil, nil
	end
	local ok, decoded = pcall(json.deserialize, bytes)
	local value = if ok then json.asObject(decoded) else nil
	if value == nil then
		return nil, "receipt_invalid"
	end
	local status = value.status
	if
		value.contract ~= contract.name
		or value.target ~= contract.target
		or value.universeId ~= contract.universeId
		or value.placeId ~= contract.placeId
	then
		return nil, "receipt_invalid"
	end
	local allowed: { [string]: boolean } = table.clone(baseFields)
	local published = status == "PUBLISHED_AWAITING_PLAYER" or status == "VERIFIED"
	local stopped = status == "REFUSED" or status == "AMBIGUOUS" or status == "HOLD"
	if status ~= "PENDING" then
		if not (published or stopped) or type(value.reason) ~= "string" then
			return nil, "receipt_invalid"
		end
		allowed.reason = true
		for _, field in publishedFields do
			if published and value[field] == nil then
				return nil, "receipt_invalid"
			end
			allowed[field] = true
		end
		allowed.publishFailure = stopped
		allowed.playerObservation = status == "HOLD" or status == "VERIFIED"
		if status == "VERIFIED" and value.playerObservation == nil then
			return nil, "receipt_invalid"
		end
	end
	if not contract.validate(value, allowed) or not Evidence.exactKeys(value, allowed) then
		return nil, "receipt_invalid"
	end
	return value, nil
end

return { decode = decode }
