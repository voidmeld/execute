--!strict

local json = require("@std/json")

export type Project = { name: string, servePort: number, servePlaceIds: { number } }
export type Io = {
	read: (path: string) -> string?,
	write: (path: string, contents: string) -> (),
	now: () -> number,
}

local RojoEndpoint = {}

RojoEndpoint.CONFIRMATION = "Unlisted PlaceId"

function RojoEndpoint.macEditPlace(placeId: string, universeId: string): ({ string }?, string?)
	if not placeId:match("^[1-9]%d*$") then
		return nil, "place_id_invalid"
	end
	if not universeId:match("^[1-9]%d*$") then
		return nil, "universe_id_invalid"
	end
	return {
		"/usr/bin/open",
		`roblox-studio:1+task:EditPlace+placeId:{placeId}+universeId:{universeId}`,
	}, nil
end

function RojoEndpoint.studioPlace(command: string): (string?, string?)
	local executable, arguments = command:match("^%s*(.-)%s+(%-.*)$")
	local name = (executable or ""):match("[^/\\]+$")
	if arguments == nil or (name ~= "RobloxStudio" and name ~= "RobloxStudioBeta.exe") then
		return nil, nil
	end
	local padded = " " .. arguments .. " "
	local found: { [string]: string } = {}
	local link = padded:match('%s%-protocolString[%s=]+"?roblox%-studio:([^%s"]+)')
	for field in (link or ""):gmatch("[^+]+") do
		local key, value = field:match("^(%w+):([1-9]%d*)$")
		if key and value then
			found[key] = value
		end
	end
	local function flag(key: string): string?
		local value: string? = padded:match("%s%-%-?" .. key .. "[%s=]+([1-9]%d*)%s")
		return value
	end
	return found.placeId or flag("placeId"), found.universeId or flag("universeId")
end

local function positiveInteger(value: unknown, limit: number): number?
	if type(value) ~= "number" or value ~= math.floor(value) or value < 1 or value > limit then
		return nil
	end
	return value
end

function RojoEndpoint.project(value: json.Value): (Project?, string?)
	local object = json.asObject(value)
	if object == nil then
		return nil, "project_invalid"
	end
	local name = object.name
	if type(name) ~= "string" or name == "" then
		return nil, "project_name_missing"
	end
	local port = positiveInteger(object.servePort, 65535)
	if port == nil then
		return nil, "serve_port_missing"
	end
	local ids = json.asArray(object.servePlaceIds)
	if ids == nil or #ids == 0 then
		return nil, "serve_place_ids_missing"
	end
	local placeIds: { number } = {}
	for _, id in ids do
		local placeId = positiveInteger(id, 2 ^ 53)
		if placeId == nil then
			return nil, "serve_place_id_invalid"
		end
		table.insert(placeIds, placeId)
	end
	return { name = name, servePort = port, servePlaceIds = placeIds }, nil
end

function RojoEndpoint.pin(settings: json.Object, project: Project, now: number): json.Object
	local pinned = table.clone(settings)
	local prior = table.clone(json.asObject(settings.Rojo_priorEndpoints) or {})
	for _, placeId in project.servePlaceIds do
		prior[string.format("%d", placeId)] = {
			port = tostring(project.servePort),
			projectName = project.name,
			timestamp = now,
		}
	end
	pinned.Rojo_priorEndpoints = prior
	pinned.Rojo_autoReconnect = true
	if pinned.Rojo_confirmationBehavior ~= "Never" then
		pinned.Rojo_confirmationBehavior = RojoEndpoint.CONFIRMATION
	end
	return pinned
end

local function decodeObject(bytes: string?, missing: string, invalid: string): (json.Object?, string?)
	if bytes == nil then
		return nil, missing
	end
	local ok, decoded = pcall(json.deserialize, bytes)
	local object = if ok then json.asObject(decoded) else nil
	if object == nil then
		return nil, invalid
	end
	return object, nil
end

function RojoEndpoint.pinFile(settingsPath: string, projectPath: string, io: Io): (boolean, string?)
	local projectObject, projectError = decodeObject(io.read(projectPath), "project_unreadable", "project_invalid")
	if projectObject == nil then
		return false, projectError
	end
	local project, invalid = RojoEndpoint.project(projectObject)
	if project == nil then
		return false, invalid
	end
	local settings, settingsError =
		decodeObject(io.read(settingsPath) or "{}", "settings_unreadable", "settings_invalid")
	if settings == nil then
		return false, settingsError
	end
	io.write(settingsPath, json.serialize(RojoEndpoint.pin(settings, project, io.now())))
	return true, nil
end

return table.freeze(RojoEndpoint)
