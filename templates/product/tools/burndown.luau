--!strict

local Checklist = require("@execute/tools/lib/checklist")
local fs = require("@std/fs")

local rows = Checklist.ledger(fs.readFileToString("ACCEPTANCE.md"))
print(Checklist.line("ACCEPTANCE.md", Checklist.tally(rows)))
