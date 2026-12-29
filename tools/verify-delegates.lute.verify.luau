--!strict
local spec = require("./spec")
type Delegate = { name: string, own: unknown, verify: unknown }
local delegates: { Delegate } = {
	{
		name = "attribute access",
		own = require("../extensions/luau/attribute-access"),
		verify = require("@verify/src/roblox/attribute-access"),
	},
	{ name = "bloat check", own = require("./lib/bloat-check"), verify = require("@verify/src/checks/bloat") },
	{
		name = "call scanner",
		own = require("../extensions/luau/call-scanner"),
		verify = require("@verify/src/checks/call-scanner"),
	},
	{
		name = "register limit",
		own = require("../extensions/luau/register-limit"),
		verify = require("@verify/src/checks/register-limit"),
	},
	{
		name = "silent fallbacks",
		own = require("../extensions/luau/silent-fallbacks"),
		verify = require("@verify/src/checks/silent-fallbacks"),
	},
	{
		name = "source scan",
		own = require("../extensions/luau/source-scan"),
		verify = require("@verify/src/checks/source-scan"),
	},
}
return spec(function(it, expect, describe)
	describe("Verify delegates", function()
		for _, delegate in delegates do
			it(`exports the {delegate.name} module that Verify specifies`, function()
				expect(delegate.own == delegate.verify):toBe(true)
			end)
		end
	end)
end)
