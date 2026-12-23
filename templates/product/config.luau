--!strict

return {
	luau = {
		languagemode = "strict",
		typeerrors = true,
		linterrors = true,
		aliases = {
			verify = "./.lpm/verify@<verify>",
			lute = "~/.lute/typedefs/<sdk>/lute",
			std = "~/.lute/typedefs/<sdk>/std",
			execute = "./.lpm/execute@<rev>",
		},
	},
}
