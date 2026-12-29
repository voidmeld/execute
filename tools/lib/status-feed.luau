--!strict
local json = require("@std/json")
local HostLoad = require("./host-load")
local Process = require("./operator-process")
local Stall = require("./stall-state")
export type Acceptance = {
	total: number,
	pass: number,
	sourcePass: number?,
	partial: number?,
	fail: number?,
	unmeasured: number?,
}
export type Landing = { revision: string, ageSeconds: number, waiting: number }
export type Snapshot = {
	timestamp: number,
	acceptance: Acceptance?,
	landing: Landing?,
	pressure: HostLoad.Pressure?,
	stalled: { Stall.Finding }?,
	bloated: { HostLoad.Bloat }?,
	orphans: { Stall.Process }?,
	blockers: { Process.Blocker }?,
	waitingOnOwner: { string }?,
	activeWorkers: number?,
	note: string?,
}
export type Event = {
	kind: string,
	title: string,
	summary: string,
	revision: string?,
	artifacts: { string }?,
	fields: { [string]: string }?,
}
export type Sink = (url: string, body: string) -> (boolean, string?)
export type Delivery = { sent: number, failed: { string } }
local StatusFeed = {}
local function ageText(seconds: number): string
	local clamped = math.max(0, seconds)
	if clamped < 3600 then
		return ("%dm"):format(math.floor(clamped / 60))
	end
	return ("%.1fh"):format(clamped / 3600)
end
local function section(lines: { string }, label: string, items: { string }, separator: string)
	table.insert(
		lines,
		if #items == 0 then label .. ": none" else ("%s: %d - %s"):format(label, #items, table.concat(items, separator))
	)
end
function StatusFeed.formatText(snapshot: Snapshot, now: number?): string
	local clock = now or snapshot.timestamp
	local lines: { string } = {}
	if snapshot.acceptance then
		local acc = snapshot.acceptance
		local parts: { string } = {}
		local function part(label: string, count: number?)
			if count ~= nil then
				table.insert(parts, ("%s %d"):format(label, count))
			end
		end
		part("source-pass", acc.sourcePass)
		part("partial", acc.partial)
		part("fail", acc.fail)
		part("unmeasured", acc.unmeasured)
		local detail = if #parts > 0 then " (" .. table.concat(parts, ", ") .. ")" else ""
		table.insert(lines, ("Acceptance: %d/%d pass%s"):format(acc.pass, acc.total, detail))
	end
	if snapshot.landing then
		local land = snapshot.landing
		table.insert(
			lines,
			("Main: %s (%s ago, %d waiting)"):format(land.revision, ageText(land.ageSeconds), land.waiting)
		)
	end
	if snapshot.pressure then
		table.insert(
			lines,
			("Host: %s; %s"):format(
				HostLoad.describe(snapshot.pressure.sample),
				HostLoad.describeSwap(snapshot.pressure.swap)
			)
		)
	end
	if snapshot.activeWorkers ~= nil then
		table.insert(lines, ("Workers: %d active"):format(snapshot.activeWorkers))
	end
	local stalled: { string } = {}
	for _, item in snapshot.stalled or {} do
		table.insert(stalled, ("%s (%s %s)"):format(item.id, item.reason, ageText(item.stalledSeconds)))
	end
	section(lines, "Stalled", stalled, ", ")
	if snapshot.bloated then
		local items: { string } = {}
		for _, item in snapshot.bloated do
			table.insert(items, HostLoad.describeBloat(item))
		end
		section(lines, "Bloated idle processes", items, ", ")
	end
	if snapshot.orphans then
		local items: { string } = {}
		for _, item in snapshot.orphans do
			table.insert(items, ("%s pid %d (%s)"):format(item.name, item.pid, ageText(item.ageSeconds)))
		end
		section(lines, "Orphaned daemons", items, ", ")
	end
	local blockers: { string } = {}
	for _, item in snapshot.blockers or {} do
		table.insert(blockers, ("%s (%s: %s)"):format(item.id, ageText(clock - item.since), item.summary))
	end
	section(lines, "Blockers", blockers, ", ")
	section(lines, "Waiting on owner", snapshot.waitingOnOwner or {}, "; ")
	if snapshot.note and snapshot.note ~= "" then
		table.insert(lines, "Note: " .. snapshot.note)
	end
	return table.concat(lines, "\n")
end
function StatusFeed.formatJson(snapshot: Snapshot): string
	local body: { [string]: json.Value } = { timestamp = snapshot.timestamp }
	if snapshot.acceptance then
		local acc = snapshot.acceptance
		body.acceptance = json.object({
			total = acc.total,
			pass = acc.pass,
			sourcePass = acc.sourcePass,
			partial = acc.partial,
			fail = acc.fail,
			unmeasured = acc.unmeasured,
		})
	end
	if snapshot.landing then
		body.landing = json.object({
			revision = snapshot.landing.revision,
			ageSeconds = snapshot.landing.ageSeconds,
			waiting = snapshot.landing.waiting,
		})
	end
	if snapshot.pressure then
		local pressure: { [string]: json.Value } = {}
		if snapshot.pressure.sample then
			pressure.load =
				json.object({ average = snapshot.pressure.sample.average, cores = snapshot.pressure.sample.cores })
		end
		if snapshot.pressure.swap then
			pressure.swap = json.object({
				usedMiB = snapshot.pressure.swap.usedMiB,
				totalMiB = snapshot.pressure.swap.totalMiB,
				freeMiB = snapshot.pressure.swap.freeMiB,
				ratio = snapshot.pressure.swap.ratio,
			})
		end
		body.pressure = json.object(pressure)
	end
	if snapshot.activeWorkers ~= nil then
		body.activeWorkers = snapshot.activeWorkers
	end
	local stalledValues: json.Array = {}
	for _, item in snapshot.stalled or {} do
		table.insert(
			stalledValues,
			json.object({
				id = item.id,
				reason = item.reason,
				stalledSeconds = item.stalledSeconds,
				pid = item.pid,
				detail = item.detail,
			})
		)
	end
	body.stalled = stalledValues
	if snapshot.bloated then
		local values: json.Array = {}
		for _, item in snapshot.bloated do
			table.insert(
				values,
				json.object({
					pid = item.pid,
					name = item.name,
					ageSeconds = item.ageSeconds,
					cpuPercent = item.cpuPercent,
					footprintMiB = item.footprintMiB,
					compressedMiB = item.compressedMiB,
				})
			)
		end
		body.bloated = values
	end
	if snapshot.orphans then
		local values: json.Array = {}
		for _, item in snapshot.orphans do
			table.insert(values, json.object({ pid = item.pid, name = item.name, ageSeconds = item.ageSeconds }))
		end
		body.orphans = values
	end
	local blockerValues: json.Array = {}
	for _, item in snapshot.blockers or {} do
		table.insert(
			blockerValues,
			json.object({
				id = item.id,
				summary = item.summary,
				since = item.since,
				ownerAction = item.ownerAction,
			})
		)
	end
	body.blockers = blockerValues
	local waitValues: json.Array = {}
	for _, item in snapshot.waitingOnOwner or {} do
		table.insert(waitValues, item)
	end
	body.waitingOnOwner = waitValues
	if snapshot.note and snapshot.note ~= "" then
		body.note = snapshot.note
	end
	return json.serialize(json.object(body))
end
local sortedKeys = require("./ops-util").sortedKeys
function StatusFeed.payload(event: Event, format: string?): string
	local chosen = format or "json"
	assert(chosen == "json" or chosen == "webhook", "unsupported payload format: " .. chosen)
	if chosen == "json" then
		local body: { [string]: json.Value } = { kind = event.kind, title = event.title, summary = event.summary }
		if event.revision then
			body.revision = event.revision
		end
		if event.artifacts then
			local items: json.Array = {}
			for _, artifact in event.artifacts do
				table.insert(items, artifact)
			end
			body.artifacts = items
		end
		if event.fields then
			local fields: { [string]: json.Value } = {}
			for _, key in sortedKeys(event.fields) do
				fields[key] = event.fields[key]
			end
			body.fields = json.object(fields)
		end
		return json.serialize(json.object(body))
	end
	local embedFields: json.Array = {}
	if event.revision then
		table.insert(embedFields, json.object({ name = "Revision", value = event.revision, inline = true }))
	end
	if event.fields then
		for _, key in sortedKeys(event.fields) do
			table.insert(embedFields, json.object({ name = key, value = event.fields[key], inline = true }))
		end
	end
	if event.artifacts and #event.artifacts > 0 then
		table.insert(
			embedFields,
			json.object({ name = "Artifacts", value = table.concat(event.artifacts, "\n"), inline = false })
		)
	end
	local embed: { [string]: json.Value } =
		{ title = ("[%s] %s"):format(event.kind, event.title), description = event.summary }
	if #embedFields > 0 then
		embed.fields = embedFields
	end
	local embeds: json.Array = { json.object(embed) }
	return json.serialize(json.object({ content = ("[%s] %s"):format(event.kind, event.title), embeds = embeds }))
end
function StatusFeed.publish(event: Event, urls: { string }, sink: Sink, format: string?): Delivery
	local body = StatusFeed.payload(event, format)
	local sent = 0
	local failed: { string } = {}
	for _, url in urls do
		local called, ok, detail = pcall(sink, url, body)
		if called and ok then
			sent += 1
		else
			local reason = if not called then tostring(ok) else tostring(detail or "delivery failed")
			table.insert(failed, url .. ": " .. reason)
		end
	end
	return { sent = sent, failed = failed }
end
return StatusFeed
