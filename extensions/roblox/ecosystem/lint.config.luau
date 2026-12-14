--!strict

local Ecosystem = require("@execute/extensions/roblox/ecosystem/rules")
local fs = require("@std/fs")
local load: (string) -> { package: Ecosystem.Manifest } = require

return {
	lute = {
		lint = {
			ignores = { "pkg.lock.luau", ".lpm/**", ".lute/**", "packages/**" },
			globals = {},
			rulepaths = Ecosystem.rulepaths(load("./pkg").package, fs),
		},
	},
}
