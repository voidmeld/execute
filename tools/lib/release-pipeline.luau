--!strict
local json = require("@std/json")
local CheckoutCheck = require("./checkout-check")
local Command = require("./command-result")
local Journal = require("./release-journal")
local PlaceJobs = require("../../extensions/roblox/place-jobs")
local Promotion = require("./promotion")
local ReleaseCandidate = require("./release-candidate")

export type Phase = "frozen" | "held" | "published"
export type Record = {
	contract: string,
	channel: string,
	commit: string,
	tree: string,
	root: string,
	phase: Phase,
	targets: { string },
	versions: { [string]: string },
	files: { [string]: string },
}
export type Frozen = { tree: string, root: string, files: { [string]: string } }
export type Step = { passed: boolean, name: string, reason: string, detail: string? }
export type Check = { name: string, run: () -> (string?, string?) }
export type Channel = { name: string, targets: { string } }
export type Paths = { active: (channel: string) -> string, retained: (channel: string, commit: string) -> string }
export type Pipeline = {
	contract: string,
	label: string,
	channels: { Channel },
	paths: Paths,
	store: Journal.Store,
	preflight: (channel: string, commit: string) -> { Check },
	freeze: (commit: string) -> (Frozen?, string?, string?),
	verify: (record: Record) -> string?,
	publish: (record: Record, target: string) -> (string?, string?),
	banked: (record: Record) -> string?,
	lock: (work: () -> Promotion.Outcome) -> Promotion.Outcome,
	log: (line: string) -> (),
	uploads: number?,
	retain: ((channel: string, commit: string) -> string)?,
}
export type Change = { path: string, kind: "added" | "changed" | "removed" }
export type Extended = { start: () -> CheckoutCheck.Run, last: string }
export type Git = (arguments: { string }) -> Command.Ended & { read stdout: string, read stderr: string }

local Pipeline = {}

local function commitName(value: string): boolean
	return (#value == 40 or #value == 64) and value:match("^[0-9a-f]+$") ~= nil
end

local function hold(name: string, reason: string, detail: string?): Step
	return { passed = false, name = name, reason = reason, detail = detail }
end

local function pass(name: string, reason: string, detail: string?): Step
	return { passed = true, name = name, reason = reason, detail = detail }
end

function Pipeline.line(label: string, channel: string, step: Step): string
	return ("%s: %s %s %s %s%s"):format(
		label,
		channel,
		step.name,
		if step.passed then "PASS" else "HOLD",
		step.reason,
		if step.detail then " " .. step.detail else ""
	)
end

local function texts(value: json.Value): { [string]: string }?
	local object = json.asObject(value)
	if object == nil then
		return nil
	end
	local result: { [string]: string } = {}
	for key, entry in object do
		if type(key) == "string" then
			if type(entry) ~= "string" then
				return nil
			end
			result[key] = entry
		end
	end
	return result
end

local function object(values: { [string]: string }): json.Object
	local copy: { [string]: json.Value } = {}
	for key, value in values do
		copy[key] = value
	end
	return json.object(copy)
end

local function count(values: { [string]: string }): number
	local total = 0
	for _ in values do
		total += 1
	end
	return total
end

function Pipeline.encode(record: Record): string
	return json.serialize({
		contract = record.contract,
		channel = record.channel,
		commit = record.commit,
		tree = record.tree,
		root = record.root,
		phase = record.phase,
		targets = table.clone(record.targets),
		versions = object(record.versions),
		files = object(record.files),
	})
end

function Pipeline.decode(bytes: string?, contract: string, channel: string): Record?
	if bytes == nil then
		return nil
	end
	local parsed, value = pcall(json.deserialize, bytes)
	local row = if parsed then json.asObject(value) else nil
	if row == nil or row.contract ~= contract or row.channel ~= channel then
		return nil
	end
	local commit, tree, root, phase = row.commit, row.tree, row.root, row.phase
	local targetRows, versions, files = json.asArray(row.targets), texts(row.versions), texts(row.files)
	if
		type(commit) ~= "string"
		or not commitName(commit)
		or type(tree) ~= "string"
		or not commitName(tree)
		or type(root) ~= "string"
		or root == ""
		or not (phase == "frozen" or phase == "held" or phase == "published")
		or targetRows == nil
		or versions == nil
		or files == nil
	then
		return nil
	end
	local targets: { string } = {}
	for _, target in targetRows do
		if type(target) ~= "string" or table.find(targets, target) then
			return nil
		end
		table.insert(targets, target)
	end
	for target in versions do
		if not table.find(targets, target) then
			return nil
		end
	end
	if #targets == 0 or (phase == "published" and count(versions) ~= #targets) then
		return nil
	end
	return {
		contract = contract,
		channel = channel,
		commit = commit,
		tree = tree,
		root = root,
		phase = phase,
		targets = targets,
		versions = versions,
		files = files,
	}
end

function Pipeline.candidate(record: Record): ReleaseCandidate.Candidate
	return { commit = record.commit, files = record.files }
end

local function same(left: Record, right: Record): boolean
	local before, after = table.clone(left), table.clone(right)
	before.phase, after.phase = "frozen", "frozen"
	before.versions, after.versions = {}, {}
	return Journal.sameDocument(Pipeline.encode(before), Pipeline.encode(after))
end

local function extends(later: Record, earlier: Record): boolean
	for target, version in earlier.versions do
		if later.versions[target] ~= version then
			return false
		end
	end
	return earlier.phase ~= "published" or later.phase == "published"
end

function Pipeline.resume(pipeline: Pipeline, channel: string, commit: string): (Record?, string?)
	local bytes = pipeline.store.read(pipeline.paths.active(channel))
	local active = Pipeline.decode(bytes, pipeline.contract, channel)
	if bytes ~= nil and active == nil then
		return nil, "pipeline_record_invalid"
	end
	local retainedBytes = pipeline.store.read(pipeline.paths.retained(channel, commit))
	local retained = Pipeline.decode(retainedBytes, pipeline.contract, channel)
	if retainedBytes ~= nil and (retained == nil or retained.commit ~= commit) then
		return nil, "pipeline_record_invalid"
	elseif active ~= nil and active.commit == commit then
		if retained == nil or not same(retained, active) or not extends(retained, active) then
			return nil, "pipeline_record_mismatch"
		end
	elseif retained ~= nil and (retained.phase ~= "frozen" or count(retained.versions) > 0) then
		return nil, "pipeline_commit_repeated"
	end
	if retained == nil then
		return nil, nil
	elseif retained.phase == "published" and active ~= nil and active.phase == "published" then
		return nil, "pipeline_already_published"
	end
	return retained, nil
end

function Pipeline.save(pipeline: Pipeline, record: Record): string?
	local bytes = Pipeline.encode(record)
	return Journal.write(pipeline.store, pipeline.paths.retained(record.channel, record.commit), bytes)
		or Journal.write(pipeline.store, pipeline.paths.active(record.channel), bytes)
end

function Pipeline.published(pipeline: Pipeline, channel: string, commit: string): boolean
	local record = Pipeline.decode(pipeline.store.read(pipeline.paths.active(channel)), pipeline.contract, channel)
	return record ~= nil and record.commit == commit and record.phase == "published" and pipeline.banked(record) == nil
end

local function position(pipeline: Pipeline, channel: string): number?
	for index, candidate in pipeline.channels do
		if candidate.name == channel then
			return index
		end
	end
	return nil
end

local function start(pipeline: Pipeline, index: number, commit: string): (Record?, Step?)
	local channel = pipeline.channels[index]
	local frozen: Frozen? = nil
	if index == 1 then
		local prepared, reason, detail = pipeline.freeze(commit)
		if prepared == nil then
			return nil, hold("freeze", reason or "pipeline_freeze_failed", detail)
		end
		frozen = prepared
	else
		local from = pipeline.channels[index - 1].name
		local previous = Pipeline.decode(pipeline.store.read(pipeline.paths.active(from)), pipeline.contract, from)
		if previous == nil or previous.commit ~= commit or previous.phase ~= "published" then
			return nil, hold("promote", "pipeline_promotion_missing", from)
		end
		local unproven = pipeline.banked(previous)
		if unproven then
			return nil, hold("promote", "pipeline_promotion_unproven", from .. ":" .. unproven)
		end
		frozen = previous
	end
	local source = assert(frozen)
	return {
		contract = pipeline.contract,
		channel = channel.name,
		commit = commit,
		tree = source.tree,
		root = source.root,
		phase = "frozen",
		targets = table.clone(channel.targets),
		versions = {},
		files = table.clone(source.files),
	},
		nil
end

local function upload(pipeline: Pipeline, record: Record): Step
	local refusal: Step? = nil
	local saving, pending = false, false
	local function persist()
		pending = true
		if saving then
			return
		end
		saving = true
		while pending do
			pending = false
			local problem = Pipeline.save(pipeline, record)
			if problem then
				refusal = refusal or hold("upload", "pipeline_record_unsaved", problem)
			end
		end
		saving = false
	end
	local remaining: { string } = {}
	for _, target in record.targets do
		if record.versions[target] == nil then
			table.insert(remaining, target)
		end
	end
	local jobs = PlaceJobs.run(remaining, pipeline.uploads or 1, function(target: string): boolean
		if refusal ~= nil then
			return false
		end
		pipeline.log(("%s: %s upload START target=%s"):format(pipeline.label, record.channel, target))
		local version, problem = pipeline.publish(record, target)
		if version == nil then
			refusal = refusal or hold("upload", problem or "pipeline_publish_refused", target)
			return false
		end
		record.versions[target] = version
		record.phase = "held"
		persist()
		return true
	end)
	for index, job in jobs do
		if not job.ok then
			refusal = refusal or hold("upload", "pipeline_publish_threw", remaining[index] .. ":" .. job.reason)
		end
	end
	return refusal or pass("upload", "uploaded", ("%d targets"):format(#record.targets))
end

local function release(pipeline: Pipeline, index: number, commit: string, report: (Step) -> boolean): boolean
	local channel = pipeline.channels[index]
	local resumed, refused = Pipeline.resume(pipeline, channel.name, commit)
	if refused then
		return report(hold("record", refused, commit))
	end
	local created, problem: Step? = nil, nil
	if resumed == nil then
		created, problem = start(pipeline, index, commit)
	elseif table.concat(resumed.targets, "\n") ~= table.concat(channel.targets, "\n") then
		problem = hold("record", "pipeline_targets_changed", commit)
	end
	local record = resumed or created
	if problem ~= nil or record == nil then
		return report(problem or hold("record", "pipeline_record_missing", commit))
	end
	local changed = pipeline.verify(record)
	if changed then
		return report(hold("candidate", changed))
	end
	local unsaved = Pipeline.save(pipeline, record)
	if unsaved then
		return report(hold("record", "pipeline_record_unsaved", unsaved))
	end
	report(pass("record", if resumed then "resumed" else "frozen", commit))
	if not report(upload(pipeline, record)) then
		return false
	end
	local after = pipeline.verify(record)
	if after then
		return report(hold("candidate", after))
	end
	local unproven = pipeline.banked(record)
	if unproven then
		return report(hold("bank", unproven))
	end
	record.phase = "published"
	local unfinished = Pipeline.save(pipeline, record)
	if unfinished then
		return report(hold("bank", "pipeline_record_unsaved", unfinished))
	end
	report(pass("bank", "published", commit))
	local retain = pipeline.retain
	if retain then
		local kept, detail = pcall(retain, channel.name, commit)
		pipeline.log(
			("%s: %s retention %s %s"):format(
				pipeline.label,
				channel.name,
				if kept then "DONE" else "INCOMPLETE",
				tostring(detail)
			)
		)
	end
	return true
end

function Pipeline.run(pipeline: Pipeline, channel: string, commit: string, reason: string): Promotion.Outcome
	local lines: { string } = {}
	local function report(step: Step): boolean
		local line = Pipeline.line(pipeline.label, channel, step)
		table.insert(lines, line)
		pipeline.log(line)
		return step.passed
	end
	local index = position(pipeline, channel)
	if index == nil then
		return { ok = report(hold("preflight", "pipeline_channel_unknown")), lines = lines }
	elseif not reason:find("%S") then
		return { ok = report(hold("preflight", "pipeline_reason_missing")), lines = lines }
	elseif not commitName(commit) then
		return { ok = report(hold("preflight", "pipeline_commit_invalid", commit)), lines = lines }
	end
	return pipeline.lock(function(): Promotion.Outcome
		for _, check in pipeline.preflight(channel, commit) do
			local problem, detail = check.run()
			if problem then
				return { ok = report(hold(check.name, problem, detail)), lines = lines }
			end
			report(pass(check.name, "clean"))
		end
		return { ok = release(pipeline, index, commit, report), lines = lines }
	end)
end

function Pipeline.diff(before: { [string]: string }, after: { [string]: string }): { Change }
	local changes: { Change } = {}
	local function add(path: string, kind: "added" | "changed" | "removed")
		table.insert(changes, { path = path, kind = kind })
	end
	for path, digest in after do
		if before[path] == nil then
			add(path, "added")
		elseif before[path] ~= digest then
			add(path, "changed")
		end
	end
	for path in before do
		if after[path] == nil then
			add(path, "removed")
		end
	end
	table.sort(changes, function(left: Change, right: Change): boolean
		return left.path < right.path
	end)
	return changes
end

function Pipeline.preview(pipeline: Pipeline, channel: string, commit: string, files: { [string]: string }?): { string }
	local lines: { string } = {}
	local function add(step: Step)
		table.insert(lines, Pipeline.line(pipeline.label, channel, step))
	end
	local index = position(pipeline, channel)
	if index == nil then
		add(hold("preview", "pipeline_channel_unknown"))
		return lines
	end
	local record, refused = Pipeline.resume(pipeline, channel, commit)
	if refused then
		add(hold("preview", refused, commit))
		return lines
	end
	local remaining: { string } = {}
	for _, target in pipeline.channels[index].targets do
		if record == nil or record.versions[target] == nil then
			table.insert(remaining, target)
		end
	end
	add(pass("preview", if record then "resumes" else "starts", "uploads " .. table.concat(remaining, ", ")))
	local after = files or (if record then record.files else nil)
	local active = Pipeline.decode(pipeline.store.read(pipeline.paths.active(channel)), pipeline.contract, channel)
	if after == nil or active == nil or active.phase ~= "published" then
		add(pass("preview", "comparison_unavailable"))
		return lines
	end
	local changes = Pipeline.diff(active.files, after)
	add(pass("preview", ("%d files differ"):format(#changes), "from " .. active.commit))
	for _, change in changes do
		table.insert(lines, "  " .. change.kind .. " " .. change.path)
	end
	return lines
end

function Pipeline.sequence(sequence: Promotion.Sequence, extended: Extended?): Promotion.Outcome
	if extended == nil then
		return Promotion.sequence(sequence)
	end
	assert(table.find(sequence.channels, extended.last), "expected the last channel in the sequence")
	local check = extended.start()
	local function failed(channel: string): string?
		local log = check.failure()
		if log == nil then
			return nil
		end
		local line = sequence.held(channel, "extended_check_failed", log)
		sequence.log(line)
		return line
	end
	local guarded = table.clone(sequence)
	guarded.stage = function(channel: string): Promotion.Outcome
		if channel == extended.last then
			check.close()
		end
		local before = failed(channel)
		if before then
			return { ok = false, lines = { before } }
		end
		return sequence.stage(channel)
	end
	local ran, outcome = pcall(Promotion.sequence, guarded)
	check.settle()
	if not ran then
		error(outcome, 0)
	end
	return outcome
end

function Pipeline.checkout(git: Git, exists: (path: string) -> boolean, root: string, commit: string): string?
	assert(root:sub(1, 1) == "/" and commitName(commit), "expected an absolute checkout path and a full commit ID")
	local function at(...: string): string?
		local result = git({ "-C", root, ... })
		return if Command.passed(result) then (result.stdout:gsub("%s+$", "")) else nil
	end
	if
		not exists(root) and not Command.passed(git({ "worktree", "add", "--detach", "--no-checkout", root, commit }))
	then
		return "release_checkout_refused"
	end
	local directory = at("rev-parse", "--path-format=absolute", "--git-dir")
	if directory == nil or at("rev-parse", "--show-prefix") ~= "" then
		return "release_checkout_refused"
	elseif directory == at("rev-parse", "--path-format=absolute", "--git-common-dir") then
		return "release_checkout_primary"
	elseif at("checkout", "--detach", "--force", commit) == nil then
		return "release_checkout_refused"
	elseif at("clean", "-fd") == nil then
		return "release_checkout_unclean"
	end
	return if at("rev-parse", "HEAD") == commit then nil else "release_checkout_changed"
end

function Pipeline.fingerprint(git: Git, root: string, digest: (string) -> string): string?
	local head = git({ "-C", root, "rev-parse", "HEAD" })
	local status = git({ "-C", root, "status", "--porcelain", "--untracked-files=no" })
	return if Command.passed(head) and Command.passed(status) then digest(head.stdout .. status.stdout) else nil
end

return table.freeze(Pipeline)
