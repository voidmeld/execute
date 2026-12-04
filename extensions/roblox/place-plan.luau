--!strict
local Journal = require("../../tools/lib/release-journal")

export type Paths = {
	active: string,
	revision: string,
	archive: string,
	previousArchive: string?,
}

local function activate(store: Journal.Store, paths: Paths, previous: string?, bytes: string): string?
	if store.read(paths.active) ~= previous then
		return "candidate_pointer_changed"
	end
	if store.read(paths.revision) ~= nil or store.read(paths.archive) ~= nil then
		return "candidate_source_repeated"
	end
	local archive = paths.previousArchive
	if previous ~= nil then
		if archive == nil then
			return "candidate_plan_invalid"
		end
		local existing = store.read(archive)
		if existing ~= nil and existing ~= previous then
			return "historical_plan_collision"
		end
		if existing == nil and Journal.write(store, archive, previous) ~= nil then
			return "historical_plan_archive_incomplete"
		end
		if store.read(archive) ~= previous then
			return "historical_plan_archive_mismatch"
		end
	end
	if Journal.write(store, paths.revision, bytes) ~= nil then
		return "candidate_source_incomplete"
	end
	if archive ~= nil and previous ~= nil and store.read(archive) ~= previous then
		return "historical_plan_archive_mismatch"
	end
	if store.read(paths.active) ~= previous or store.read(paths.revision) ~= bytes then
		return "candidate_pointer_changed"
	end
	if Journal.write(store, paths.active, bytes) ~= nil then
		return "candidate_pointer_incomplete"
	end
	return nil
end

local function update(store: Journal.Store, active: string, revision: string, previous: string, bytes: string): string?
	if store.read(revision) ~= previous or store.read(active) ~= previous then
		return "candidate_pointer_changed"
	end
	if Journal.write(store, revision, bytes) ~= nil then
		return "candidate_source_incomplete"
	end
	if store.read(active) ~= previous then
		return "candidate_pointer_changed"
	end
	if Journal.write(store, active, bytes) ~= nil then
		return "candidate_pointer_incomplete"
	end
	return nil
end

export type Entry = { path: string, missing: string }
local function freeze(
	entries: { Entry },
	prefetch: ({ string }) -> (),
	fingerprint: (string) -> string?
): ({ [string]: string }?, string?)
	local paths = {}
	for _, entry in entries do
		table.insert(paths, entry.path)
	end
	prefetch(paths)
	local files: { [string]: string } = {}
	for _, entry in entries do
		local value = fingerprint(entry.path)
		if value == nil then
			return nil, entry.missing
		end
		files[entry.path] = value
	end
	return files, nil
end

return { activate = activate, update = update, freeze = freeze }
