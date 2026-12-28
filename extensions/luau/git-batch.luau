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

local function invalidPath(path: string): boolean
	return path == ""
		or path:find("\0", 1, true) ~= nil
		or path:sub(1, 1) == "/"
		or ("/" .. path .. "/"):find("/%.%.?/") ~= nil
end

function GitBatch.hashWorkingTreeFiles(host: Host, root: string, paths: { string }): ({ string }?, string?)
	if root == "" or root:find("\0", 1, true) then
		return nil, "working_root_invalid"
	end
	local lines: { string } = {}
	local positions: { [string]: number } = {}
	for _, path in paths do
		if invalidPath(path) then
			return nil, "working_path_invalid:" .. path
		end
		if not positions[path] then
			local escaped = path:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r")
			table.insert(lines, '"' .. escaped .. '"\n')
			positions[path] = #lines
		end
	end
	if #lines == 0 then
		return {}, nil
	end
	local output, problem = host.batch({ host.git, "-C", root, "hash-object", "--stdin-paths" }, table.concat(lines))
	if not output then
		return nil, "working_batch_failed:" .. (problem or root)
	end
	local normalized = output:gsub("\r\n", "\n"):gsub("\n$", "")
	local ids = string.split(normalized, "\n")
	if #ids ~= #lines or (#ids[1] ~= 40 and #ids[1] ~= 64) then
		return nil, "working_batch_invalid"
	end
	for _, id in ids do
		if #id ~= #ids[1] or not id:match("^%x+$") then
			return nil, "working_batch_invalid"
		end
	end
	local hashes: { string } = {}
	for index, path in paths do
		hashes[index] = ids[positions[path]]
	end
	return hashes, nil
end

function GitBatch.read(host: Host, commit: string, paths: { string }): (Contents?, string?)
	if (#commit ~= 40 and #commit ~= 64) or not commit:match("^%x+$") then
		return nil, "candidate_commit_invalid"
	end
	local requests = { commit .. "^{commit}" }
	local unique: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, path in paths do
		if invalidPath(path) then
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

function GitBatch.verifyTree(
	host: Host,
	commit: string,
	expectedTree: string,
	expected: Contents,
	extraPaths: { string }?
): string?
	if (#commit ~= 40 and #commit ~= 64) or not commit:match("^%x+$") then
		return "candidate_commit_invalid"
	end
	if (#expectedTree ~= 40 and #expectedTree ~= 64) or not expectedTree:match("^%x+$") then
		return "candidate_tree_invalid"
	end
	local paths: { string } = {}
	for path in expected do
		if invalidPath(path) then
			return "candidate_path_invalid:" .. path
		end
		table.insert(paths, path)
	end
	table.sort(paths)
	local extraSet: { [string]: boolean } = {}
	for _, path in extraPaths or {} do
		if invalidPath(path) then
			return "candidate_path_invalid:" .. path
		end
		extraSet[path] = true
	end
	local requests: { string } = { commit .. "^{commit}", commit .. "^{tree}" }
	for _, path in paths do
		table.insert(requests, commit .. ":" .. path)
	end
	local output, problem = host.batch(
		{ host.git, "--no-replace-objects", "cat-file", "--batch-check", "-Z" },
		table.concat(requests, "\0") .. "\0"
	)
	if not output then
		return "candidate_batch_failed:" .. (problem or commit)
	end
	if output:sub(-1) ~= "\0" then
		return "candidate_batch_invalid"
	end
	local records = string.split(output:sub(1, -2), "\0")
	if #records ~= #requests then
		return "candidate_batch_invalid"
	end
	if not records[1]:lower():match("^" .. commit:lower() .. " commit %d+$") then
		return "candidate_commit_missing:" .. commit
	end
	if not records[2]:lower():match("^" .. expectedTree:lower() .. " tree %d+$") then
		return "candidate_checkout_changed"
	end
	local dynamicExpected: Contents = {}
	local dynamicCount = 0
	for index, path in paths do
		local line = records[index + 2]
		local missingPrefix = commit .. ":" .. path .. " missing"
		if line == missingPrefix then
			dynamicExpected[path] = expected[path]
			dynamicCount += 1
		else
			local oid, kind = line:match("^(%x+) (%a+) %d+$")
			if not oid or (#oid ~= 40 and #oid ~= 64) then
				return "candidate_batch_invalid"
			end
			if kind ~= "blob" then
				return "candidate_file_not_blob:" .. path
			end
			if extraSet[path] then
				dynamicExpected[path] = expected[path]
				dynamicCount += 1
			end
		end
	end
	if dynamicCount > 0 then
		return GitBatch.problem(host, commit, dynamicExpected)
	end
	return nil
end

local function invalidArgument(value: string): boolean
	return value == "" or value:sub(1, 1) == "-" or value:find("[%s%z]") ~= nil
end

function GitBatch.remoteRef(host: Host, remote: string, ref: string): (string?, string?)
	if invalidArgument(remote) then
		return nil, "remote_name_invalid"
	end
	if invalidArgument(ref) then
		return nil, "remote_ref_invalid:" .. ref
	end
	local output, problem = host.batch({ host.git, "ls-remote", "--heads", remote, ref }, "")
	if not output then
		return nil, "remote_batch_failed:" .. (problem or ref)
	end
	local wanted = "refs/heads/" .. ref
	local found: string? = nil
	for line in output:gmatch("[^\r\n]+") do
		local id, name = line:match("^(%x+)\t(%S+)$")
		if not id or (#id ~= 40 and #id ~= 64) then
			return nil, "remote_batch_invalid"
		end
		if name == wanted then
			if found then
				return nil, "remote_ref_ambiguous:" .. ref
			end
			found = id
		end
	end
	if not found then
		return nil, "remote_ref_missing:" .. ref
	end
	return found, nil
end

return table.freeze(GitBatch)
