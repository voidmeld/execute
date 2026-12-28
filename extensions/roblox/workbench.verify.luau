--!strict
local json = require("@std/json")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Workbench = require("./workbench")

local SOCKETS = table.concat({
	"p50",
	"crojo",
	"n127.0.0.1:34872",
	"TST=LISTEN",
	"p60",
	"cRobloxStu",
	"n127.0.0.1:51000->127.0.0.1:34872",
	"TST=ESTABLISHED",
	"p70",
	"cother",
	"n*:34873",
	"TST=LISTEN",
}, "\n")

local MOVES: Workbench.Moves =
	{ build = "build {name}", open = "open {name}", reconnect = "reconnect", restart = "restart {name}" }

local function windows(): { Workbench.Window }
	return Workbench.inspect({
		{ name = "main", path = "main.project.json", port = 34872, pid = 60 },
		{ name = "side", path = "side.project.json", port = 34873, pid = 61 },
		{ name = "idle", path = "idle.project.json", port = 34874 },
		{ name = "new", path = "new.project.json", locked = true },
	}, { sockets = SOCKETS, memory = "   50 1024\n   60 4194304\n" })
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("Studio workbench", function()
		it("reads the serve port and mounts one project from another path", function()
			local source = '{"name":"main","servePort":34872,"globIgnorePaths":["x"],"tree":{"$className":"DataModel"}}'
			expect(Workbench.port(source)):toBe(34872)
			expect(Workbench.port('{"servePort":0}')):toBe(nil)
			expect(Workbench.port("broken")):toBe(nil)
			local mounted = assert(json.asObject(json.deserialize(Workbench.mount(source, "builds/a.project.json"))))
			expect(mounted.servePort):toBe(34872)
			expect(mounted.globIgnorePaths):toBe(nil)
			expect(assert(json.asObject(mounted.tree))["$path"]):toBe("builds/a.project.json")
		end)

		it("binds a listener to Rojo and a connection to the exact Studio process", function()
			local listening, connected, server = Workbench.sockets(SOCKETS, 34872, 60)
			expect({ listening, connected }):toEqual({ true, true })
			expect(server):toBe(50)
			local _, stranger = Workbench.sockets(SOCKETS, 34872, 61)
			expect(stranger):toBe(false)
			expect((Workbench.sockets(SOCKETS, 34873, 61))):toBe(false)
			expect(windows()[1].studioBytes):toBe(4 * 1024 ^ 3)
		end)

		it("prints one move for each unhealthy window and ignores an idle project", function()
			local lines: { string } = {}
			local limits: Workbench.Limits = { studioBytes = 2 * 1024 ^ 3, serverBytes = 1024 ^ 3 }
			for _, item in Workbench.items(windows(), MOVES, limits) do
				table.insert(lines, (if item.broken then "! " else "") .. item.text .. " -> " .. tostring(item.move))
			end
			expect(lines):toEqual({
				"main window uses 4.00 GiB -> restart main",
				"! side Rojo server is not listening on 34873 -> open side",
				"! new project is not built -> build new",
				"! new window is closed -> open new",
			})
		end)

		it("opens servers before windows and stops at a silent server", function()
			local events: { string } = {}
			local ready = true
			local host: Workbench.OpenHost = {
				serve = function(window)
					table.insert(events, "serve " .. window.name)
				end,
				listening = function()
					return ready
				end,
				open = function(window)
					table.insert(events, "open " .. window.name)
				end,
				wait = function() end,
				attempts = 2,
			}
			local chosen = assert(Workbench.select(windows(), { "idle", "main" }))
			expect(Workbench.open(chosen, host)):toBe(nil)
			expect(events):toEqual({ "serve idle", "open idle" })
			ready = false
			table.clear(events)
			expect(Workbench.open(chosen, host)):toBe("workbench_server_silent:idle")
			expect(events):toEqual({ "serve idle" })
			expect(Workbench.open(windows(), host)):toBe("workbench_server_silent:side")
			local _, unknown = Workbench.select(windows(), { "missing" })
			expect(unknown):toBe("workbench_unknown:missing")
		end)

		it("closes only an unlocked window that lost its live server", function()
			local rows = windows()
			rows[1].connected = false
			local function close(): boolean
				return true
			end
			expect(Workbench.reconnect(rows, close)):toEqual({ "main" })
			rows[1].locked = true
			expect(Workbench.reconnect(rows, close)):toEqual({})
		end)

		it("restarts under an exclusive lock and always releases it", function()
			local events: { string } = {}
			local free, editing, failing = true, true, false
			local function event(name: string): () -> ()
				return function()
					table.insert(events, name)
					assert(not (failing and name == "stop"), "listener changed")
				end
			end
			local steps: Workbench.Restart = {
				take = function()
					return free
				end,
				release = event("release"),
				editing = function()
					return editing
				end,
				close = event("close"),
				stop = event("stop"),
				open = event("open"),
			}
			expect(Workbench.restart(steps)):toBe(nil)
			expect(events):toEqual({ "close", "stop", "open", "release" })
			table.clear(events)
			failing = true
			expect(assert(Workbench.restart(steps)):find("workbench_restart_failed:", 1, true)):toBe(1)
			expect(events):toEqual({ "close", "stop", "release" })
			table.clear(events)
			editing = false
			expect(Workbench.restart(steps)):toBe("workbench_not_editing")
			free = false
			expect(Workbench.restart(steps)):toBe("workbench_locked")
			expect(events):toEqual({ "release" })
		end)
	end)
end
