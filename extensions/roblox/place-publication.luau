--!strict
local Evidence = require("./place-evidence")

export type Request = {
	key: string,
	universeId: string,
	placeId: string,
	root: boolean,
	artifact: string,
}
export type Host = {
	readPlace: (string, string, string) -> unknown,
	publish: (string, string, string, string) -> (string, unknown, unknown),
	preflightRefusal: (unknown) -> string?,
	validDestination: (unknown, string) -> boolean,
	describeFailure: (unknown) -> string,
}

local function run(request: Request, host: Host): (string, string, { [string]: unknown }, string?)
	local fields: { [string]: unknown } = {}
	local function readback()
		return Evidence.readback(host.readPlace, request.key, request.universeId, request.placeId, request.root)
	end
	local before, problem = readback()
	if before == nil then
		return "REFUSED", assert(problem), fields, nil
	end
	fields.prePublishIdentity = { path = before.path, root = before.root }
	local sent, version, destination, response =
		pcall(host.publish, request.key, request.universeId, request.placeId, request.artifact)
	if not sent then
		local reason = host.preflightRefusal(version)
		if reason then
			fields.publishFailure = version
			return "REFUSED", reason, fields, nil
		end
		fields.publishFailure = { reason = "publish_ambiguous", detail = host.describeFailure(version) }
		return "AMBIGUOUS", "publish_ambiguous", fields, nil
	end
	local exact = Evidence.version(version)
	fields.placeVersionId = exact
	if not host.validDestination(destination, request.universeId) then
		return "AMBIGUOUS", "publish_preflight_invalid", fields, exact
	end
	fields.openCloudPreflight = destination
	if exact == nil or not Evidence.matchesResponse(response, exact) then
		return "AMBIGUOUS", "publish_response_invalid", fields, exact
	end
	fields.publishResponse = response
	local after, afterProblem = readback()
	if after == nil then
		return "HOLD", assert(afterProblem), fields, exact
	end
	fields.readback = { endpoint = Evidence.url(request.universeId, request.placeId), place = after }
	return "PUBLISHED", "published", fields, exact
end

local function retryPreflight(
	publish: (string, string, string, string) -> (string, unknown, unknown),
	refusal: (unknown) -> string?,
	delays: { number },
	wait: (number) -> ()
): (string, string, string, string) -> (string, unknown, unknown)
	return function(key, universeId, placeId, artifact)
		for _, delay in delays do
			local ok, version, preflight, response = pcall(publish, key, universeId, placeId, artifact)
			if ok then
				return version, preflight, response
			end
			if refusal(version) == nil then
				error(version, 0)
			end
			wait(delay)
		end
		return publish(key, universeId, placeId, artifact)
	end
end

return { run = run, retryPreflight = retryPreflight }
