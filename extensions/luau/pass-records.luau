--!strict
local PassRecords = {}
local RULE = "ended-by-exit "

export type Git = (args: { string }) -> (boolean, string)
export type Listed = { name: string, directory: boolean, modified: number }
export type Store = {
	read: (path: string) -> string?,
	write: (path: string, text: string) -> (),
	list: (directory: string) -> { Listed },
	remove: (path: string) -> (),
}
export type Records = { store: Store, root: string, keepSeconds: number }

function PassRecords.sealed(proof: string): string
	return RULE .. proof
end

function PassRecords.name(kind: string, value: string): string
	assert(value:match("^[%w][%w_%.%-]*$") ~= nil, ("invalid %s name: %s"):format(kind, value))
	return value
end

function PassRecords.key(git: Git, fresh: boolean): string?
	if fresh then
		return nil
	end
	local statusOk, status = git({ "status", "--porcelain", "--untracked-files=normal" })
	if not statusOk or status ~= "" then
		return nil
	end
	local treeOk, tree = git({ "rev-parse", "HEAD^{tree}" })
	if not treeOk then
		return nil
	end
	return tree:match("^(%x+)%s*$")
end

local function path(records: Records, key: string, group: string): string
	assert(key:match("^%x+$") ~= nil, "invalid tree key: " .. key)
	return records.root .. "/" .. key .. "/" .. PassRecords.name("group", group)
end

function PassRecords.hit(records: Records, key: string, group: string, runtime: string): boolean
	return records.store.read(path(records, key, group)) == PassRecords.sealed(runtime)
end

function PassRecords.record(records: Records, key: string, group: string, runtime: string)
	records.store.write(path(records, key, group), PassRecords.sealed(runtime))
end

function PassRecords.prune(records: Records, now: number)
	for _, entry in records.store.list(records.root) do
		if entry.directory and entry.name:match("^%x+$") and now - entry.modified > records.keepSeconds then
			records.store.remove(records.root .. "/" .. entry.name)
		end
	end
end

return PassRecords
