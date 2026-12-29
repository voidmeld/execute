--!strict
type Named = { read name: string }
return function<T>(items: { T & Named }, names: { string }): ({ T }, string?)
	local selected: { T } = {}
	local found: { [string]: boolean } = {}
	for _, item in items do
		if table.find(names, item.name) then
			found[item.name] = true
			table.insert(selected, item)
		end
	end
	for _, name in names do
		if not found[name] then
			return selected, name
		end
	end
	return selected, nil
end
