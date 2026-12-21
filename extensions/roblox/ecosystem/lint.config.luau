--!strict

local Ecosystem = require("@execute/extensions/roblox/ecosystem/rules")
local fs = require("@std/fs")
local load: (string) -> { package: Ecosystem.Manifest } = require

local hostSetup = { "src/server/main.server.luau", "src/client/main.client.luau" }

return {
	lute = {
		lint = {
			ignores = { "pkg.lock.luau", ".lpm/**", ".lute/**", "packages/**" },
			globals = {},
			rulepaths = Ecosystem.rulepaths(load("./pkg").package, fs),
			ruleconfigs = {
				facet_boundaries = { ignores = hostSetup },
				play_boundaries = { ignores = hostSetup },
			},
		},
	},
}
