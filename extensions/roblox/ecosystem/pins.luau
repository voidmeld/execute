--!strict

export type Pin =
	{ read source: string, read rev: string, read commit: string, read dev: boolean, read follows: string? }

local pins: { read [string]: Pin } = {
	compose = {
		source = "https://github.com/voidmeld/compose",
		rev = "v0.11.0",
		commit = "92884bcc3ccb9aa2ac170207664956acebc91e5b",
		dev = false,
		follows = "facet",
	},
	facet = {
		source = "https://github.com/josha/Facet",
		rev = "v0.26.0",
		commit = "35de254f639d5885cf13363c2cc771d9d882e76c",
		dev = false,
	},
	generate = {
		source = "https://github.com/voidmeld/generate",
		rev = "v0.20.0",
		commit = "a33dd6e089190002d19aad182ad64321320dc514",
		dev = true,
	},
	play = {
		source = "https://github.com/voidmeld/play",
		rev = "v0.45.0",
		commit = "274890b7e798b510c543db2ab56e022037433a4d",
		dev = false,
	},
	verify = {
		source = "https://github.com/voidmeld/verify",
		rev = "v0.25.2",
		commit = "0af2189faddbc0811ca99121b476e72b5fa3e25d",
		dev = true,
	},
}

return table.freeze(pins)
