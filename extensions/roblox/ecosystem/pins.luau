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
		rev = "v0.25.0",
		commit = "25155e5d27433cab8f70c46baf510dd514512033",
		dev = false,
	},
	generate = {
		source = "https://github.com/voidmeld/generate",
		rev = "v0.19.0",
		commit = "99db0ba237cdb886e3b909d50757b17803a2f93d",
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
		rev = "v0.23.0",
		commit = "abb049b88f749aa4374045233cc0715fa70b243e",
		dev = true,
	},
}

return table.freeze(pins)
