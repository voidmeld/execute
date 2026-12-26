--!strict

return {
	luau = {
		languagemode = "strict",
		typeerrors = true,
		linterrors = true,
		aliases = {
			lute = "~/.lute/typedefs/1.0.1/lute",
			std = "~/.lute/typedefs/1.0.1/std",
			verify = "./.lpm/verify@v0.25.0",
			execute = ".",
		},
	},
}
