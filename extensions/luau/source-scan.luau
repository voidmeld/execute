--!strict

local Check = require("@verify/src/checks/source-scan")

export type Host = Check.Host
export type Reconciled<Hit, Entry> = Check.Reconciled<Hit, Entry>

return Check
