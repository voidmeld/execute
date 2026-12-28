--!strict
export type Models = { heavy: string, medium: string, light: string }
export type Efforts = { heavy: string?, medium: string?, light: string? }
export type Harness = {
	engine: string,
	command: string?,
	models: Models,
	efforts: Efforts?,
	args: (string, string, string, string?) -> { string },
	reportOnStdout: boolean,
	promptFlag: string?,
	exhaustedUntil: (string, number) -> number?,
}
return table.freeze({})
