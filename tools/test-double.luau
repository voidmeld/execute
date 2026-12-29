--!strict
local Double = {}

function Double.returns<T>(value: T): (...unknown) -> T
	return function(...: unknown)
		return value
	end
end

function Double.collect<T>(items: { T }): (T, ...unknown) -> ()
	return function(item: T, ...: unknown)
		table.insert(items, item)
	end
end
function Double.fail(message: string): (...unknown) -> never
	return function(...: unknown): never
		error(message)
	end
end
function Double.reject(message: string): (...unknown) -> ()
	return function(...: unknown)
		error(message)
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
