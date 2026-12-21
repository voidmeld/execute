--!strict

export type Pin = { read source: string, read rev: string, read dev: boolean, read follows: string? }

local pins: { read [string]: Pin } = {
	compose = { source = "https://github.com/voidmeld/compose", rev = "v0.8.12", dev = false, follows = "facet" },
	facet = { source = "https://github.com/josha/Facet", rev = "v0.22.23", dev = false },
	generate = { source = "https://github.com/voidmeld/generate", rev = "v0.15.0", dev = true },
	play = { source = "https://github.com/voidmeld/play", rev = "v0.41.2", dev = false },
	verify = { source = "https://github.com/voidmeld/verify", rev = "v0.19.0", dev = true },
}

return table.freeze(pins)
