--!strict
local process = require("@std/process")
process.exit(require("@verify/src/checks").agenticCli(process.args))
