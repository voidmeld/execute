--!strict

return {
	luau = {
		languageMode = "strict",
		typeErrors = true,
		lintErrors = true,
		aliases = {
			verify = "./.lpm/verify@<verify>",
			lute = "~/.lute/typedefs/<sdk>/lute",
			std = "~/.lute/typedefs/<sdk>/std",
			execute = "./.lpm/execute@<rev>",
		},
	},
}
