--!strict

local Checks = require("@verify/src/checks")
local Finish = require("./lib/check-result")

Finish("check-no-any", Checks.noAny({ untracked = true, exclude = { ["pkg.lock.luau"] = true } }))
