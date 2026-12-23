--!strict
local Command = require("./command-result")
local crypto = require("@lute/crypto")
local fs = require("@std/fs")
local json = require("@std/json")
local process = require("@std/process")
local Files = {}
local sequence = 0
function Files.sha256(body: string): string
	local hash = crypto.digest(crypto.hash.sha256, body)
	return ("%08x%08x%08x%08x%08x%08x%08x%08x"):format(
		bit32.byteswap(buffer.readu32(hash, 0)),
		bit32.byteswap(buffer.readu32(hash, 4)),
		bit32.byteswap(buffer.readu32(hash, 8)),
		bit32.byteswap(buffer.readu32(hash, 12)),
		bit32.byteswap(buffer.readu32(hash, 16)),
		bit32.byteswap(buffer.readu32(hash, 20)),
		bit32.byteswap(buffer.readu32(hash, 24)),
		bit32.byteswap(buffer.readu32(hash, 28))
	)
end

function Files.unique(): string
	sequence += 1
	return ("%d-%d-%d"):format(process.pid(), os.time(), sequence)
end

function Files.readFile(path: string): string?
	return if fs.exists(path) then fs.readFileToString(path) else nil
end

function Files.writeFile(path: string, value: string)
	local temp = path .. "." .. Files.unique() .. ".tmp"
	fs.writeStringToFile(temp, value)
	fs.move(temp, path, { overwrite = true })
end

function Files.stringFields(text: string): { [string]: string }
	local decoded = json.deserialize(text)
	assert(type(decoded) == "table", "invalid record")
	local fields: { [string]: string } = {}
	for key, value in decoded do
		if type(key) == "string" and type(value) == "string" then
			fields[key] = value
		end
	end
	return fields
end

function Files.processState(pid: number, utc: boolean?): (string?, string?)
	local command = { "/bin/ps", "-p", tostring(pid), "-o", "stat=,lstart=" }
	local result =
		process.run(if utc then { "/usr/bin/env", "LC_ALL=C", "TZ=UTC0", table.unpack(command) } else command)
	if Command.code(result) == 1 and result.stderr == "" and not result.stdout:find("%S") then
		return nil, nil
	end
	assert(Command.passed(result), "process identity: " .. result.stderr)
	local state, start = result.stdout:match("^%s*(%S+)%s+(.-)%s*$")
	assert(state and start and start ~= "", "missing process identity for PID " .. pid)
	return if state:sub(1, 1) == "Z" then nil else start, state
end

return Files
