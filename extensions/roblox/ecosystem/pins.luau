--!strict

export type Pin =
	{ read source: string, read rev: string, read commit: string, read dev: boolean, read follows: string? }

local pins: { read [string]: Pin } = {
	compose = {
		source = "https://github.com/voidmeld/compose",
		rev = "v0.10.2",
		commit = "514fe5f76ba9e3133707976071f31a6dd8be5c8d",
		dev = false,
		follows = "facet",
	},
	facet = {
		source = "https://github.com/josha/Facet",
		rev = "v0.24.0",
		commit = "da40f6ab4c96ec7bc98150797572fb679577849b",
		dev = false,
	},
	generate = {
		source = "https://github.com/voidmeld/generate",
		rev = "v0.18.0",
		commit = "87bfe0cf0779c2fbd0826e6892125b50dcc8c652",
		dev = true,
	},
	play = {
		source = "https://github.com/voidmeld/play",
		rev = "v0.43.0",
		commit = "a0ffff35f0ee745db9b860f1b6c5ef1134b8affe",
		dev = false,
	},
	verify = {
		source = "https://github.com/voidmeld/verify",
		rev = "v0.22.3",
		commit = "c038bb16d5cb24c69f630a7fa8c5834802fb7bcc",
		dev = true,
	},
}

return table.freeze(pins)
