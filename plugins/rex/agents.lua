-- Discover Rex terminal agents, select their current status and build Rex CLI requests.
local function object(value)
    return type(value) == "table" and value or {}
end

local function str(value)
    if type(value) == "string" then return value end
end

local function sessions(list)
    local ids = {}
    for _, session in ipairs(object(list.sessions)) do
        ids[#ids+1] = str(object(session).session_id)
    end
    return ids
end

local function terminal(session, label, window, block)
    if str(session) and str(window.window_id) and str(block) then
        return {sessionID = session, sessionLabel = str(label) or "", windowID = window.window_id,
                windowLabel = str(window.label) or "", blockID = block}
    end
end

local function terminals(view)
    local out = {}
    for _, w in ipairs(object(view.windows)) do
        for _, layer in ipairs(object(object(w).layers)) do
            for _, b in ipairs(object(object(layer).blocks)) do
                if (str(object(b).creator_name) or ""):match("%.terminal$") then
                    out[#out+1] = terminal(view.session_id, view.label, w, b.block_id)
                end
            end
        end
    end
    return out
end

local function created(input)
    local window = object(object(input.reply.initial_windows)[1])
    return terminal(input.reply.session_id, input.label, window, object(window.block_ids)[1])
end

local function agent(input)
    local fg = object(input.process.foreground)
    -- The newest record and newest non-empty message can be from different updates.
    local newest, message, messageTime
    for _, record in ipairs(object(input.status.records)) do
        if type(record) == "table" then
            local time = str(record.updated_at) or ""
            if not newest or time > (str(newest.updated_at) or "") then newest = record end
            local msg = (str(record.msg) or ""):match("^%s*(.-)%s*$")
            if msg ~= "" and (not messageTime or time > messageTime) then
                message, messageTime = msg, time
            end
        end
    end
    if newest and str(newest.state) then
        local app = str(newest.effective_app) or str(newest.app) or str(object(newest.owner).name) or "agent"
        return {state = newest.state, app = app, cwd = str(fg.cwd), message = message}
    end
    if str(fg.name) then
        for _, known in ipairs(input.known) do
            if fg.name:lower() == known then return {state = "running", app = fg.name, cwd = str(fg.cwd)} end
        end
    end
    return nil
end

local function client(reply)
    for _, c in ipairs(object(reply.clients)) do
        local info = object(object(c).info)
        if info.kind == "app" and info.platform == "macos" and str(c.client_id) then return {id = str(c.client_id)} end
    end
    return nil
end

local function rank(state)
    return ({blocked = 0, working = 1, running = 1, done = 2})[state] or 3
end

return {
    sessions = sessions, terminals = terminals, created = created, agent = agent, rank = rank, client = client,
    list = function(_) return {"api", "call", "session.list"} end,
    view = function(t) return {"api", "call", "-s", t.session, "session.view"} end,
    method = function(t) return {"api", "call", "-s", t.session, "block.method", t.payload} end,
    clients = function(_) return {"client", "ls", "--json"} end,
    -- "--": a message may begin with a dash.
    send = function(t) return {"send", "-s", t.session, "-b", t.block, "--", t.text} end,
    enter = function(t) return {"send-key", "-s", t.session, "-b", t.block, "enter"} end,
    close = function(t) return {"block", "close", "-s", t.session, t.block} end,
    focus = function(t) return {"focus", "-s", t.session, t.block} end,
    mute = function(t) return {"-C", t.app, "do", "client.tab.mute", "muted=true", "window_id=" .. t.window} end,
    select = function(t)
        return {"-C", t.app, "do", "session.select", "session_id=" .. t.session, "window_id=" .. t.window}
    end,
}
