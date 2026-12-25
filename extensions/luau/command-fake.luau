--!strict

local CommandResult = require("../../tools/lib/command-result")

local CommandFake = {}

type Result = { stdout: string, stderr: string, ok: boolean, exitcode: number, signal: string?, timedOut: boolean? }

export type Call = {
	argv: { string },
	cwd: string?,
	input: string?,
}

export type Step = Call & {
	result: Result,
}

export type Fake = {
	calls: { Call },
	run: ({ string }, { read cwd: string? }?) -> Result,
	batch: ({ string }, string) -> (string?, string?),
	assertDone: () -> (),
}

function CommandFake.result(stdout: string, failure: string?): Result
	return { stdout = stdout, stderr = failure or "", ok = failure == nil, exitcode = if failure then 1 else 0 }
end

function CommandFake.new(steps: { Step }): Fake
	local calls: { Call } = {}
	local cursor = 1
	local function dispatch(argv: { string }, cwd: string?, input: string?): Result
		table.insert(calls, { argv = table.clone(argv), cwd = cwd, input = input })
		local label = ("command %d (%s)"):format(cursor, table.concat(argv, " "))
		local step = assert(steps[cursor], "unexpected " .. label)
		assert(#step.argv == #argv, label .. " argument count mismatch")
		for i, arg in argv do
			assert(step.argv[i] == arg, label .. " argument mismatch at " .. i)
		end
		assert(step.cwd == cwd, label .. " cwd mismatch")
		assert(step.input == input, label .. " stdin mismatch")
		cursor += 1
		return table.clone(step.result)
	end
	return {
		calls = calls,
		run = function(argv, options)
			return dispatch(argv, if options then options.cwd else nil, nil)
		end,
		batch = function(argv, input)
			local result = dispatch(argv, nil, input)
			if not CommandResult.passed(result) then
				return nil, CommandResult.interruption(result) or result.stderr
			end
			return result.stdout, nil
		end,
		assertDone = function()
			assert(cursor > #steps, "missing command " .. cursor)
		end,
	}
end

return table.freeze(CommandFake)
