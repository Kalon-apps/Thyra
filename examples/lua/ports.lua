--[[thyra
name = "Lua Ports"
description = "Find which process is listening on a TCP port and see its process ID and address."
symbol = "network"
argument = "Filter by port, process or PID"
output = "items"
]]

-- lsof emits a process ID (p), command (c), then one name (n) per socket.
local sockets = assert(io.popen("/usr/sbin/lsof -nP -iTCP -sTCP:LISTEN -Fpcn"))
local rows, seen = {}, {}
local pid, command
for line in sockets:lines() do
    local field, value = line:sub(1, 1), line:sub(2)
    if field == "p" then pid = value
    elseif field == "c" then command = value
    elseif field == "n" then
        -- IPv4 and IPv6 can produce identical wildcard addresses.
        local title = string.format("%s  %s (PID %s)", value, command, pid)
        if not seen[title] then
            rows[#rows + 1] = {
                title = title,
                symbol = "network",
                actions = {
                    {title = "Copy Row", copy = title},
                    {title = "Copy PID", copy = pid},
                    {title = "Copy Address", copy = value}
                }
            }
            seen[title] = true
        end
    end
end
local ok, _, code = sockets:close()
-- lsof exits with status 1 when the selection is empty.
if not ok and code ~= 1 then error("Could not list listening sockets") end
return rows
