--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")

type DirectoryCase = (name: string, prefix: string, body: (string) -> ()) -> ()
type Register = (index<Bdd.Bdd, "it">, typeof(Verify.expect), index<Bdd.Bdd, "describe">, DirectoryCase) -> ()

return function(register: Register)
	return function(suite: Verify.Harness)
		local test = Bdd.create(suite)
		local function inDirectory(name: string, prefix: string, body: (string) -> ())
			test.it(name, function()
				local Temporary = require("@verify/src/checks").temporaryDirectory
				Temporary.run(Temporary.root(), prefix, function(root)
					body(root)
					return true
				end)
			end)
		end
		register(test.it, test.expect, test.describe, inDirectory)
	end
end
