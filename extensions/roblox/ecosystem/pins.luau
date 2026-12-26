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
		rev = "v0.25.3",
		commit = "bfd8e447e99a01632029076f0b13c1d19fa79a02",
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
		rev = "v0.44.0",
		commit = "9434fcb40abf0f2c47ae247d0685ccd9bbf362d0",
		dev = false,
	},
	verify = {
		source = "https://github.com/voidmeld/verify",
		rev = "v0.25.0",
		commit = "a9e3aeb90be52aef29b3656957bd19b8778b7539",
		dev = true,
	},
}

return table.freeze(pins)
