--!strict
local Double = {}

function Double.returns<T>(value: T): (...unknown) -> T
	return function(...: unknown)
		return value
	end
end

function Double.store(files: { [string]: string }, failing: (() -> string?)?)
	return {
		read = function(path: string): string?
			return files[path]
		end,
		write = function(path: string, bytes: string)
			assert(not failing or path ~= failing(), "disk full")
			files[path] = bytes
		end,
	}
end

return Double
