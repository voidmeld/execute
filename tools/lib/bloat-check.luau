--!strict
local Check = require("@verify/src/checks/bloat")
export type Rule = Check.Rule
export type Literals = Check.Literals
export type Dates = Check.Dates
export type Policy = Check.Policy
export type Finding = Check.Finding
export type Tree = Check.Tree
export type Report = Check.Report
export type CachedFile = Check.CachedFile
export type Cache = Check.Cache
return Check
