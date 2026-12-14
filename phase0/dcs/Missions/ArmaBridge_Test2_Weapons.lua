-- Phase 0 / Test 2: can the mission script follow every weapon from release to impact,
-- and what are the exact DCS weapon type names (for weapon_map.json)?
--
-- Setup (Mission Editor, Caucasus):
--   1. Place your player aircraft (A-10C II) loaded with everything you want names for:
--      GBU-12, Mk-82, GBU-38, Mavericks, rockets, CBUs, gun.
--   2. Place a few ground targets on a flat area.
--   3. Triggers: MISSION START -> (no condition) -> DO SCRIPT FILE -> this file.
--   4. Fly, drop/fire each weapon type at least once.
-- Results: on-screen messages + Saved Games\DCS\Logs\dcs.log (search ARMABRIDGE T2).
--
-- What to report back:
--   * every "SHOT type=" line (exact weapon names)
--   * whether each weapon got an IMPACT line and how high above ground its last point was
--   * whether gun START/STOP lines appear

local TAG = "ARMABRIDGE T2 "
local tracked = {}   -- id -> {w=weapon, type=..., last=point, n=updates, t0=time}
local nextId = 1
local POLL = 0.05    -- 20 Hz tracking

local function info(msg) env.info(TAG .. msg) end
local function say(msg, t) trigger.action.outText(msg, t or 8) end

local function llStr(p)
    local lat, lon, alt = coord.LOtoLL(p)
    return string.format("%.6f,%.6f alt=%.1f", lat, lon, alt)
end

local function agl(p)
    return p.y - land.getHeight({x = p.x, y = p.z})
end

local function isPlayer(unit)
    if not unit or not unit.getPlayerName then return false end
    local ok, name = pcall(unit.getPlayerName, unit)
    return ok and name ~= nil
end

local function poll(_, now)
    for id, t in pairs(tracked) do
        if t.w:isExist() then
            local p = t.w:getPoint()
            t.last = p
            t.n = t.n + 1
            -- log every 10th update so the log stays readable
            if t.n % 10 == 0 then
                info(string.format("POS id=%d type=%s %s agl=%.1f", id, t.type, llStr(p), agl(p)))
            end
        else
            local p = t.last
            local msg = string.format("IMPACT id=%d type=%s last=%s lastAGL=%.1f updates=%d flight=%.1fs",
                id, t.type, p and llStr(p) or "nil", p and agl(p) or -1, t.n, now - t.t0)
            info(msg)
            say("T2 " .. msg, 10)
            tracked[id] = nil
        end
    end
    return now + POLL
end

local H = {}
function H:onEvent(e)
    if e.id == world.event.S_EVENT_SHOT and e.weapon and isPlayer(e.initiator) then
        local w = e.weapon
        local id = nextId; nextId = nextId + 1
        local typeName = w:getTypeName()
        local desc = w:getDesc() or {}
        local p = w:getPoint()
        tracked[id] = {w = w, type = typeName, last = p, n = 0, t0 = timer.getTime()}
        local msg = string.format("SHOT id=%d type=%s category=%s guidance=%s at %s agl=%.0f",
            id, typeName, tostring(desc.category), tostring(desc.guidance), llStr(p), agl(p))
        info(msg)
        say("T2 " .. msg, 10)
    elseif e.id == world.event.S_EVENT_SHOOTING_START and isPlayer(e.initiator) then
        local msg = "GUN START weapon_name=" .. tostring(e.weapon_name)
        info(msg); say("T2 " .. msg, 5)
    elseif e.id == world.event.S_EVENT_SHOOTING_END and isPlayer(e.initiator) then
        local msg = "GUN STOP weapon_name=" .. tostring(e.weapon_name)
        info(msg); say("T2 " .. msg, 5)
    end
end

world.addEventHandler(H)
timer.scheduleFunction(poll, nil, timer.getTime() + POLL)
info("loaded")
say("ARMABRIDGE Test 2 (weapon tracking) loaded", 10)
