--!strict
local Checklist = require("./checklist")
local Base = require("./operator-lanes")
export type Item = Base.Item
export type Source = Base.Source
export type Branch = Base.Branch
export type Host = Base.Host
export type Lanes = Base.Lanes
export type Tiers = Base.Tiers
export type Route = Base.Route
export type Live = Base.Live
export type Release = Base.Release
export type Cadence = Base.Cadence
local Brief =
	{ compose = Base.api.compose, branches = Base.api.branches, lanes = Base.api.lanes, landings = Base.api.landings }
function Brief.routing(routes: { Route }): string
	local described: { string } = {}
	for _, route in routes do
		local models, efforts = route.models, route.efforts
		local tiers = { models.heavy, models.medium, models.light }
		local text = table.concat(tiers, ", ")
		if efforts and models.heavy == models.medium and models.heavy == models.light then
			text = ("%s, effort %s/%s/%s"):format(
				models.heavy,
				efforts.heavy or "default",
				efforts.medium or "default",
				efforts.light or "default"
			)
		end
		table.insert(described, ("%s (%s)"):format(route.engine, text))
	end
	return if #described == 0
		then "Routing: no helper is configured."
		else "Routing: helpers run in this order when available, with tiers listed heavy to light: " .. table.concat(
			described,
			"; "
		) .. "."
end
local function short(release: string): string
	return if #release == 40 or #release == 64 then release:sub(1, 9) else release
end
function Brief.release(release: Release): { Item }
	local items: { Item } = {}
	local live, held = release.live, release.held
	if live == nil then
		table.insert(items, { text = "no published release identified" })
	else
		table.insert(items, { text = ("%s %s"):format(short(live.release), live.subject) })
		local result, value = live.entry.result, live.entry.value
		if result == "pass" then
			table.insert(items, { text = ("entered in %g s"):format(value or 0) })
		elseif result == "unproven" then
			table.insert(
				items,
				{ text = "nobody has entered " .. short(live.release), move = release.moves.enter, broken = true }
			)
		else
			local limit = if release.limit then (", over %g"):format(release.limit) else ""
			table.insert(items, {
				text = if result == "slow"
					then ("entering it took %g s%s"):format(value or 0, limit)
					else "entering it was refused",
				move = release.moves.fix,
				broken = true,
			})
		end
		table.insert(items, { text = ("%d commits on trunk since this release"):format(live.ahead) })
	end
	if held then
		local cases = if #held.cases > 0
			then (", %d failing: %s"):format(#held.cases, table.concat(held.cases, "; "))
			else ""
		table.insert(items, {
			text = ("%s is held: %s%s"):format(short(held.release), held.reason, cases),
			move = if #held.cases > 0 then release.moves.fix else release.moves.resume,
			broken = true,
		})
	end
	return items
end
function Brief.alert(release: Release, now: number): string?
	local live = release.live
	if live == nil or live.entry.result == "pass" then
		return nil
	end
	local minutes = if live.publishedAt then math.max(0, (now - live.publishedAt) // 60) else nil
	return ("RELEASE FIX FIRST | %s %s | entry %s | latest hold: %s"):format(
		short(live.release),
		if minutes then ("live for %dh %dm"):format(minutes // 60, minutes % 60) else "live age unknown",
		live.entry.result,
		if release.held then release.held.reason else "none recorded"
	)
end
function Brief.velocity(label: string, tally: Checklist.Tally, previous: string?): string
	local current = Checklist.line(label, tally)
	local before: { [string]: number } = {}
	local known = false
	for name, count in (previous or ""):gmatch("%f[%a]([%a%- ]-) (%d+)%f[%D]") do
		before[name] = tonumber(count) or 0
		known = true
	end
	if not known then
		return current .. " | first check-in"
	end
	local changes: { string } = {}
	local function add(name: string, after: number, always: boolean)
		local change = after - (before[name] or 0)
		if always or after > 0 or before[name] ~= nil then
			table.insert(changes, ("%s %+d"):format(name, change))
		end
	end
	for _, status in Checklist.STATUSES do
		add(status, tally.counts[status] or 0, true)
	end
	add("other", tally.counts.other or 0, false)
	add("without scenario", tally.unscripted, true)
	return current .. " | since previous check-in: " .. table.concat(changes, ", ")
end
function Brief.cadence(cadence: Cadence): { Item }
	assert(cadence.everyDays >= 1, "expected at least one day between reviews")
	local latest: string? = nil
	local lanes: { string } = {}
	local reading = false
	for line in cadence.records:gmatch("[^\r\n]+") do
		local prefix, date = line:sub(1, #cadence.completed), line:sub(#cadence.completed + 1)
		if prefix == cadence.completed and date:match("^ %d%d%d%d%-%d%d%-%d%d$") then
			local day = date:sub(2)
			reading = latest == nil or day >= latest
			if reading then
				latest = day
				lanes = {}
			end
		elseif reading then
			local lane = line:match("^|%s*%d+%s*|%s*`([%w][%w_%.%-]*)`%s*|")
			if lane then
				table.insert(lanes, lane)
			end
		end
	end
	local function due(why: string): { Item }
		return { { text = ("%s due: %s"):format(cadence.name, why), move = cadence.move } }
	end
	if latest == nil then
		return due("no completed run is recorded")
	elseif latest <= os.date("!%Y-%m-%d", cadence.now - cadence.everyDays * 86400) then
		return due("last completed " .. latest)
	end
	local open = 0
	for _, lane in lanes do
		if not cadence.landed(lane) then
			open += 1
		end
	end
	if #lanes > 0 and open == 0 then
		return due(("all %d gaps from %s have landed"):format(#lanes, latest))
	end
	return { { text = ("%s last completed %s, %d of %d gaps open"):format(cadence.name, latest, open, #lanes) } }
end
function Brief.prepend(brief: string, next: { string }): string
	local heading = "Next\n"
	if #next == 0 then
		return brief
	end
	assert(brief:sub(1, #heading) == heading, "expected a composed brief")
	return heading .. "  " .. table.concat(next, "\n  ") .. "\n" .. brief:sub(#heading + 1)
end
return Brief
