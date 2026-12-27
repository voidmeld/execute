--!strict

local json = require("@std/json")
local RojoEndpoint = require("./rojo-endpoint")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

local PROJECT = '{"name":"example-scenarios","servePort":34874,"servePlaceIds":[132560041350108]}'
local NOW = 1780000000

local function store(files: { [string]: string })
	local written: { [string]: string } = {}
	local io: RojoEndpoint.Io = {
		read = function(path: string): string?
			return written[path] or files[path]
		end,
		write = function(path: string, contents: string)
			written[path] = contents
		end,
		now = function(): number
			return NOW
		end,
	}
	return io, written
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("Rojo endpoint", function()
		test.it("opens a cloud place through the macOS Studio URL handler", function()
			local argv, reason = RojoEndpoint.macEditPlace("132560041350108", "9876543210")
			expect(reason):toBe(nil)
			expect(argv):toEqual({
				"/usr/bin/open",
				"roblox-studio:1+task:EditPlace+placeId:132560041350108+universeId:9876543210",
			})
		end)

		test.it("rejects invalid IDs and extra protocol fields in either position", function()
			for _, id in { "", "0", "01", "-1", "1.2", " 3", "1+task:EditFile", "4%20", "5\n" } do
				local place, placeError = RojoEndpoint.macEditPlace(id, "2")
				local universe, universeError = RojoEndpoint.macEditPlace("1", id)
				expect(place):toBe(nil)
				expect(placeError):toBe("place_id_invalid")
				expect(universe):toBe(nil)
				expect(universeError):toBe("universe_id_invalid")
			end
		end)

		test.it("reads the open place from a Studio command line in either launch form", function()
			local mac = "/Applications/RobloxStudio.app/Contents/MacOS/RobloxStudio"
			local link = "roblox-studio:1+task:EditPlace+placeId:12+universeId:34"
			local id = "12"
			local cases: { { command: string, place: string?, universe: string? } } = {
				{ command = `{mac} -protocolString {link} -protocolHandlerLaunch`, place = "12", universe = "34" },
				{ command = `{mac} -protocolString "{link}"`, place = "12", universe = "34" },
				{ command = `{mac} --task EditPlace --placeId 12 --universeId 34`, place = "12", universe = "34" },
				{ command = `/Users/a b/RobloxStudio --placeId={id}`, place = "12" },
				{ command = `C:\\Versions\\RobloxStudioBeta.exe -placeId 12`, place = "12" },
				{ command = `{mac} -protocolString roblox-studio:1+task:EditPlace+placeId:012` },
				{ command = `{mac} --placeId 12x` },
				{ command = mac },
				{ command = `agent -p {mac} -protocolString {link}` },
				{ command = `/Apps/RobloxCrashHandler --placeId 12` },
			}
			for _, case in cases do
				local place, universe = RojoEndpoint.studioPlace(case.command)
				expect(place):toBe(case.place)
				expect(universe):toBe(case.universe)
			end
			local argv = assert(RojoEndpoint.macEditPlace("12", "34"))
			expect((RojoEndpoint.studioPlace(`{mac} -protocolString {argv[2]}`))):toBe("12")
		end)

		test.it("records the served port for every listed place and skips the first-sync prompt", function()
			local io, written = store({
				["project.json"] = PROJECT,
				["settings.json"] = json.serialize({
					Rojo_confirmationBehavior = "Initial",
					Rojo_autoReconnect = false,
					Rojo_playSounds = true,
					Rojo_priorEndpoints = {
						["132560041350108"] = { port = "34894", projectName = "example-scenarios", timestamp = 1 },
						["42"] = { port = "34000", projectName = "other", timestamp = 2 },
					},
				}),
			})
			expect((RojoEndpoint.pinFile("settings.json", "project.json", io))):toBe(true)
			local settings = assert(json.asObject(json.deserialize(written["settings.json"])))
			local prior = assert(json.asObject(settings.Rojo_priorEndpoints))
			local pinned = assert(json.asObject(prior["132560041350108"]))
			expect({ pinned.port, pinned.projectName, pinned.timestamp }):toEqual({ "34874", "example-scenarios", NOW })
			local other = assert(json.asObject(prior["42"]))
			expect({ other.port, other.projectName, other.timestamp }):toEqual({ "34000", "other", 2 })
			expect(settings.Rojo_confirmationBehavior):toBe("Unlisted PlaceId")
			expect(settings.Rojo_autoReconnect):toBe(true)
			expect(settings.Rojo_playSounds):toBe(true)
		end)

		test.it("keeps a stricter confirmation choice and starts from empty settings", function()
			local strict = RojoEndpoint.pin({ Rojo_confirmationBehavior = "Never" }, {
				name = "example",
				servePort = 34872,
				servePlaceIds = { 7 },
			}, NOW)
			expect(strict.Rojo_confirmationBehavior):toBe("Never")
			local io, written = store({ ["project.json"] = PROJECT })
			expect((RojoEndpoint.pinFile("settings.json", "project.json", io))):toBe(true)
			expect(written["settings.json"] ~= nil):toBe(true)
		end)

		test.it("refuses projects without a serve port or listed places and leaves settings untouched", function()
			local cases: { [string]: string } = {
				['{"servePort":34872,"servePlaceIds":[1]}'] = "project_name_missing",
				['{"name":"example","servePlaceIds":[1]}'] = "serve_port_missing",
				['{"name":"example","servePort":34872}'] = "serve_place_ids_missing",
				['{"name":"example","servePort":34872,"servePlaceIds":[1.5]}'] = "serve_place_id_invalid",
				["not json"] = "project_invalid",
			}
			for project, reason in cases do
				local io, written = store({ ["project.json"] = project, ["settings.json"] = "{}" })
				local ok, refused = RojoEndpoint.pinFile("settings.json", "project.json", io)
				expect(ok):toBe(false)
				expect(refused):toBe(reason)
				expect(written["settings.json"]):toBeNil()
			end
			local io, written = store({ ["project.json"] = PROJECT, ["settings.json"] = "[" })
			expect(select(2, RojoEndpoint.pinFile("settings.json", "project.json", io))):toBe("settings_invalid")
			expect(written["settings.json"]):toBeNil()
		end)
	end)
end
