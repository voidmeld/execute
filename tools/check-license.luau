--!strict

local fs = require("@std/fs")
local process = require("@std/process")

local USAGE = "usage: lute run <execute>/tools/check-license.luau [--holder=<copyright line>] [--file=<path>]"
local holder, path = "Copyright (c) 2026 voidmeld", "LICENSE"
for index = 2, #process.args do
	local key, value = process.args[index]:match("^%-%-(%l+)=(.+)$")
	if key == "holder" and value then
		holder = value
	elseif key == "file" and value then
		path = value
	else
		error(USAGE, 0)
	end
end

local MIT_LICENSE = "MIT License\n\n"
	.. holder
	.. [[


Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
]]

if not fs.exists(path) then
	error("license: " .. path .. " is missing; run from the repository root or pass --file=<path>", 0)
end
if fs.readFileToString(path) ~= MIT_LICENSE then
	error("license: " .. path .. ' must be the exact MIT license text under the line "' .. holder .. '"', 0)
end
print("license: MIT license checked")
