--!strict

local Host = require("@execute/tools/lib/checklist-host")
local process = require("@std/process")

process.exit(Host.burndown("ACCEPTANCE.md", "lute run tools/burndown.luau"))
