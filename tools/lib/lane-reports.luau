--!strict
local Reports = {}

export type Store = {
	names: () -> { string },
	report: (string) -> string?,
	marker: (string) -> string?,
	record: (string, string) -> (),
	digest: (string) -> string,
}

function Reports.unread(store: Store): { string }
	local unread = {}
	for _, lane in store.names() do
		local report = store.report(lane)
		if report and report ~= "" and store.marker(lane) ~= store.digest(report) then
			table.insert(unread, lane)
		end
	end
	table.sort(unread)
	return unread
end

function Reports.acknowledge(store: Store, lane: string): string
	assert(lane:match("^[%w][%w_%.%-]*$"), "invalid lane name")
	local report = store.report(lane)
	assert(report and report ~= "", "no report for " .. lane)
	store.record(lane, store.digest(report))
	return report
end

return Reports
