--!strict

local Files = require("../../tools/lib/ops-files")
local Promotion = require("../../tools/lib/promotion")

local GitBatch = {}

export type Host = {
	git: string,
	batch: ({ string }, string) -> (string?, string?),
	fallback: ((string) -> string?)?,
	resolve: ((string) -> string)?,
}

export type Contents = { [string]: string }

function GitBatch.read(host: Host, commit: string, paths: { string }): (Contents?, string?)
	if (#commit ~= 40 and #commit ~= 64) or not commit:match("^%x+$") then
		return nil, "candidate_commit_invalid"
	end
	local requests = { commit .. "^{commit}" }
	local unique: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, path in paths do
		if path == "" or path:find("\0", 1, true) or path:sub(1, 1) == "/" or ("/" .. path .. "/"):find("/%.%.?/") then
			return nil, "candidate_path_invalid:" .. path
		end
		if not seen[path] then
			seen[path] = true
			table.insert(unique, path)
			table.insert(requests, commit .. ":" .. path)
		end
	end
	local contents: Contents = {}
	if #unique == 0 then
		return contents, nil
	end
	local output, problem = host.batch(
		{ host.git, "--no-replace-objects", "cat-file", "--batch", "-Z" },
		table.concat(requests, "\0") .. "\0"
	)
	if not output then
		return nil, "candidate_batch_failed:" .. (problem or commit)
	end
	local entries = Promotion.sourceEntries(output, #requests, true)
	if not entries then
		return nil, "candidate_batch_invalid"
	end
	if not output:sub(1, #commit + 8):lower():match("^" .. commit:lower() .. " commit ") then
		return nil, "candidate_commit_missing:" .. commit
	end
	local resolve, fallback = host.resolve, host.fallback
	for index, path in unique do
		local entry = entries[index + 1]
		if entry.kind == "blob" then
			local bytes = assert(entry.bytes)
			contents[path] = if resolve then resolve(bytes) else bytes
		elseif entry.kind == "missing" then
			local bytes = if fallback then fallback(path) else nil
			if not bytes then
				return nil, "candidate_file_missing:" .. path
			end
			contents[path] = bytes
		else
			return nil, "candidate_file_not_blob:" .. path
		end
	end
	return contents, nil
end

function GitBatch.digests(host: Host, commit: string, paths: { string }): (Contents?, string?)
	local contents, problem = GitBatch.read(host, commit, paths)
	if not contents then
		return nil, problem
	end
	for path, bytes in contents do
		contents[path] = Files.sha256(bytes)
	end
	return contents, nil
end

function GitBatch.problem(host: Host, commit: string, expected: Contents): string?
	local paths: { string } = {}
	for path in expected do
		table.insert(paths, path)
	end
	table.sort(paths)
	local actual, problem = GitBatch.digests(host, commit, paths)
	if not actual then
		return problem
	end
	for _, path in paths do
		if actual[path] ~= expected[path] then
			return "candidate_file_changed:" .. path
		end
	end
	return nil
end

return table.freeze(GitBatch)
