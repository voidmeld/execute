--!strict

local Command = require("./command-result")
local process = require("@std/process")
local Candidate = {}

export type Candidate = { commit: string, files: { [string]: string } }
export type Reader = {
	commit: () -> string?,
	clean: () -> boolean,
	digest: (path: string) -> string?,
}
export type Run = (command: { string }, options: process.ProcessRunOptions?) -> process.ProcessResult

function Candidate.reader(root: string, run: Run, digest: (path: string) -> string?): Reader
	local function git(...: string): string?
		local result = run({ "git", "-C", root, ... })
		return if Command.passed(result) then (result.stdout:gsub("%s+$", "")) else nil
	end
	return {
		commit = function()
			return git("rev-parse", "--verify", "HEAD^{commit}")
		end,
		clean = function()
			local marks = git("ls-files", "-v")
			local hidden = marks == nil or ("\n" .. marks):find("\n[%lS]") ~= nil
			return not hidden and git("status", "--porcelain", "--untracked-files=all") == ""
		end,
		digest = function(path)
			return digest(root .. "/" .. path)
		end,
	}
end

function Candidate.problem(candidate: Candidate, reader: Reader): string?
	local commit = reader.commit()
	if commit == nil then
		return "candidate_checkout_unreadable"
	elseif commit ~= candidate.commit then
		return "candidate_commit_changed:" .. commit
	elseif not reader.clean() then
		return "candidate_checkout_dirty"
	end
	local paths: { string } = {}
	for path in candidate.files do
		table.insert(paths, path)
	end
	table.sort(paths)
	for _, path in paths do
		local digest = reader.digest(path)
		if digest == nil then
			return "candidate_file_missing:" .. path
		elseif digest ~= candidate.files[path] then
			return "candidate_file_changed:" .. path
		end
	end
	return nil
end

function Candidate.freeze(reader: Reader, paths: { string }): (Candidate?, string?)
	local candidate: Candidate = { commit = reader.commit() or "", files = {} }
	for _, path in paths do
		local digest = reader.digest(path)
		if digest == nil then
			return nil, "candidate_file_missing:" .. path
		end
		candidate.files[path] = digest
	end
	local problem = Candidate.problem(candidate, reader)
	return if problem then nil else candidate, problem
end

return Candidate
