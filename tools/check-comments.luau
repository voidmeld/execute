--!strict

local Checks = require("@verify/src/checks")
local Finish = require("./lib/check-result")

Finish(
	"check-comments",
	Checks.comments({
		selection = { untracked = true, suffixes = { ".luau", ".lua" } },
		allowed = {
			"^%-%-!strict%s*$",
			"^%-%-!native%s*$",
			"^%-%-!optimize%s+[012]%s*$",
			"^%-%-%s*lute%-lint%-",
		},
		lineDirectives = true,
		licenseFragments = { "Copyright", "Permission is hereby granted" },
	})
)
