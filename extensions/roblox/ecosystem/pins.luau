--!strict

export type Pin =
	{ read source: string, read rev: string, read commit: string, read dev: boolean, read follows: string? }

local pins: { read [string]: Pin } = {
	compose = {
		source = "https://github.com/voidmeld/compose",
		rev = "v0.12.3",
		commit = "38c25d65a58f8894d571236a457efcaee6f2419f",
		dev = false,
		follows = "facet",
	},
	facet = {
		source = "https://github.com/josha/Facet",
		rev = "v0.26.1",
		commit = "466879adf05b943fa15e183b12721f3758cf3e9a",
		dev = false,
	},
	generate = {
		source = "https://github.com/voidmeld/generate",
		rev = "v0.21.2",
		commit = "2240406abe6561b987e298ca67ddb5dcb42c168e",
		dev = true,
	},
	play = {
		source = "https://github.com/voidmeld/play",
		rev = "v0.46.2",
		commit = "9d921abf1f0a0b929b45d0c832e52c1d18b17455",
		dev = false,
	},
	verify = {
		source = "https://github.com/voidmeld/verify",
		rev = "v0.32.0",
		commit = "d013bc6f7253bbba5addf649e14a7c06c2a85f0e",
		dev = true,
	},
}

return table.freeze(pins)
