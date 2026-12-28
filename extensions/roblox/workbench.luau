--!strict
local json = require("@std/json")
local OperatorBrief = require("../../tools/lib/operator-brief")

export type Project = { name: string, path: string, port: number?, pid: number?, locked: boolean? }
export type Observed = { sockets: string, memory: string }
export type Window = {
	name: string,
	project: string,
	port: number?,
	pid: number?,
	locked: boolean,
	listening: boolean,
	connected: boolean,
	serverPid: number?,
	studioBytes: number?,
	serverBytes: number?,
}
export type Moves = { build: string, open: string, reconnect: string, restart: string }
export type Limits = { studioBytes: number, serverBytes: number }
export type OpenHost = {
	serve: (window: Window) -> (),
	listening: (port: number) -> boolean,
	open: (window: Window) -> (),
	wait: () -> (),
	attempts: number,
}
export type Restart = {
	take: () -> boolean,
	release: () -> (),
	editing: () -> boolean,
	close: () -> (),
	stop: () -> (),
	open: () -> (),
}

local Workbench = {}

Workbench.SOCKETS = table.freeze({ "/usr/sbin/lsof", "-nP", "-iTCP", "-FpcnT" })
Workbench.MEMORY = table.freeze({ "/bin/ps", "-x", "-o", "pid=,rss=" })

function Workbench.port(source: string): number?
	local parsed, value = pcall(json.deserialize, source)
	local manifest = if parsed then json.asObject(value) else nil
	local port = if manifest then manifest.servePort else nil
	return if type(port) == "number" and port >= 1 and port <= 65535 and port % 1 == 0 then port else nil
end

function Workbench.mount(source: string, path: string): string
	local manifest = assert(json.asObject(json.deserialize(source)), "expected a Rojo project")
	local wrapper: { [string]: json.Value } = {}
	for key, value in manifest do
		if type(key) == "string" and key ~= "tree" and key ~= "globIgnorePaths" then
			wrapper[key] = value
		end
	end
	wrapper.tree = json.object({ ["$path"] = path })
	return json.serialize(json.object(wrapper))
end

function Workbench.sockets(list: string, port: number, studio: number?): (boolean, boolean, number?)
	local pid: number? = nil
	local command, address = "", ""
	local server: number? = nil
	local connected = false
	local endpoints = { ["127.0.0.1:" .. port] = true, ["[::1]:" .. port] = true }
	for field in list:gmatch("[^\r\n]+") do
		local kind, value = field:sub(1, 1), field:sub(2)
		if kind == "p" then
			pid, command, address = tonumber(value), "", ""
		elseif kind == "c" then
			command = value
		elseif kind == "n" then
			address = value
		elseif field == "TST=LISTEN" and command == "rojo" and (endpoints[address] or address == "*:" .. port) then
			server = pid
		elseif field == "TST=ESTABLISHED" and studio ~= nil and pid == studio then
			connected = connected or endpoints[address:match("%->(.+)$") or ""] == true
		end
	end
	return server ~= nil, server ~= nil and connected, server
end

function Workbench.inspect(projects: { Project }, observed: Observed): { Window }
	local memory: { [number]: number } = {}
	for pid, kilobytes in observed.memory:gmatch("(%d+)[ \t]+(%d+)") do
		memory[assert(tonumber(pid))] = assert(tonumber(kilobytes)) * 1024
	end
	local windows: { Window } = {}
	for _, project in projects do
		local listening, connected, server = false, false, nil
		if project.port then
			listening, connected, server = Workbench.sockets(observed.sockets, project.port, project.pid)
		end
		table.insert(windows, {
			name = project.name,
			project = project.path,
			port = project.port,
			pid = project.pid,
			locked = project.locked == true,
			listening = listening,
			connected = connected,
			serverPid = server,
			studioBytes = if project.pid then memory[project.pid] else nil,
			serverBytes = if server then memory[server] else nil,
		})
	end
	return windows
end

function Workbench.select(windows: { Window }, names: { string }): ({ Window }?, string?)
	if #names == 0 then
		return windows, nil
	end
	local selected: { Window } = {}
	local found: { [string]: boolean } = {}
	for _, window in windows do
		if table.find(names, window.name) then
			found[window.name] = true
			table.insert(selected, window)
		end
	end
	for _, name in names do
		if not found[name] then
			return nil, "workbench_unknown:" .. name
		end
	end
	return selected, nil
end

function Workbench.open(windows: { Window }, host: OpenHost): string?
	for _, window in windows do
		local port = window.port
		if port == nil then
			return "workbench_unbuilt:" .. window.name
		elseif not window.listening then
			host.serve(window)
			local ready = false
			for _ = 1, host.attempts do
				ready = host.listening(port)
				if ready then
					break
				end
				host.wait()
			end
			if not ready then
				return "workbench_server_silent:" .. window.name
			end
		end
	end
	for _, window in windows do
		if window.pid == nil then
			host.open(window)
		end
	end
	return nil
end

function Workbench.reconnect(windows: { Window }, close: (Window) -> boolean): { string }
	local closed: { string } = {}
	for _, window in windows do
		if window.pid ~= nil and window.listening and not window.connected and not window.locked and close(window) then
			table.insert(closed, window.name)
		end
	end
	return closed
end

function Workbench.restart(steps: Restart): string?
	if not steps.take() then
		return "workbench_locked"
	end
	local ran, problem = pcall(function(): string?
		if not steps.editing() then
			return "workbench_not_editing"
		end
		steps.close()
		steps.stop()
		steps.open()
		return nil
	end)
	steps.release()
	return if ran then problem else "workbench_restart_failed:" .. tostring(problem)
end

function Workbench.items(windows: { Window }, moves: Moves, limits: Limits): { OperatorBrief.Item }
	local items: { OperatorBrief.Item } = {}
	for _, window in windows do
		local function add(text: string, move: string, broken: boolean)
			table.insert(items, {
				text = window.name .. " " .. text,
				move = move:gsub("{name}", function()
					return window.name
				end),
				broken = broken,
			})
		end
		local function warn(label: string, bytes: number?, limit: number)
			if bytes and bytes > limit then
				add(("%s uses %.2f GiB"):format(label, bytes / 1024 ^ 3), moves.restart, false)
			end
		end
		if window.pid ~= nil or window.locked then
			if window.port == nil then
				add("project is not built", moves.build, true)
			elseif not window.listening then
				add("Rojo server is not listening on " .. window.port, moves.open, true)
			end
			if window.pid == nil then
				add("window is closed", moves.open, true)
			elseif window.listening and not window.connected then
				add("window is disconnected", moves.reconnect, true)
			end
		end
		warn("window", window.studioBytes, limits.studioBytes)
		warn("Rojo server", window.serverBytes, limits.serverBytes)
	end
	return items
end

return table.freeze(Workbench)
