--!strict

export type Pin =
	{ read source: string, read rev: string, read commit: string, read dev: boolean, read follows: string? }

local pins: { read [string]: Pin } = {
	compose = {
		source = "https://github.com/voidmeld/compose",
		rev = "v0.15.2",
		commit = "e4e8855cde2b8915b84d36f4ce8bcede9a08bbee",
		dev = false,
		follows = "facet",
	},
	facet = {
		source = "https://github.com/josha/Facet",
		rev = "v0.27.0",
		commit = "5ea5e7734e8cd25ea712a29cb0ff65d6258ae890",
		dev = false,
	},
	generate = {
		source = "https://github.com/voidmeld/generate",
		rev = "v0.23.2",
		commit = "d6d368cd8f4c26510de706074415d279ac04a37b",
		dev = true,
	},
	play = {
		source = "https://github.com/voidmeld/play",
		rev = "v0.47.0",
		commit = "01ce5e7e5e3f11ed420b6ae328f46c43d8fe3b6b",
		dev = false,
	},
	verify = {
		source = "https://github.com/voidmeld/verify",
		rev = "v0.35.0",
		commit = "44dbf35a526a023deb7114313e57eb64946658e1",
		dev = true,
	},
}

return table.freeze(pins)
