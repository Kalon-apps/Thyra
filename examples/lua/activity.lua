--[[thyra
name = "Lua Activity"
description = "Show running processes sorted by CPU usage to find busy apps and their process IDs."
symbol = "cpu"
output = "show"
]]

-- Take one snapshot, busiest processes first. Request executable names
-- without command arguments, which can contain private information.
local processes = assert(io.popen("/bin/ps -A -r -o pid=,pcpu=,comm="))
local rows = {}
for line in processes:lines() do
    local pid, cpu, path = line:match("^%s*(%d+)%s+(%S+)%s+(.+)$")
    if pid then
        local name = path:match("[^/]+$") or path
        rows[#rows + 1] = string.format("%s%%  %s (PID %s)", cpu, name, pid)
    end
end
assert(processes:close(), "Could not list running processes")
return rows
