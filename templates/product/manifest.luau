--!strict

return {
	package = {
		dependencies = {
			verify = {
				sourceKind = "github",
				source = "https://github.com/voidmeld/verify",
				rev = "<verify>",
			},
			execute = {
				sourceKind = "github",
				source = "https://github.com/voidmeld/execute",
				rev = "<rev>",
			},
		},
	},
}
