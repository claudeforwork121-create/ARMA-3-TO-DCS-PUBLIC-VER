-- Phase 0 / Test 8: can a scripted IR beam work as the JTAC's IR strobe?
--
-- Setup (Mission Editor, Caucasus, NIGHT, moon low):
--   1. Player A-10C II with NVGs (helmet NVG on; TGP/LITENING in the pod).
--   2. A BLUE infantry unit on flat ground, hidden from AI is fine. Unit name:  STROBE_JTAC
--      Put it 5 nm (9 km) from where the player starts, out in the open.
--   3. Triggers: MISSION START -> DO SCRIPT FILE -> this file.
--   4. In flight, use the F10 radio menu "Bridge Test 8".
-- Results: on-screen + dcs.log (search ARMABRIDGE T8).
--
-- This test mirrors what dcs/bridge_ms.lua does for the "strobe" message
-- (flash 0.15 s every 1.5 s, beam from a unit standing at the JTAC).
--
-- Things to check, for each menu item:
--   a) Visible through the NVGs at 2 nm, 5 nm and 10 nm?  At what range does it disappear?
--   b) Does it read as a FLASH, or a flicker / steady line? (the spot is created and destroyed each cycle)
--   c) Visible WITHOUT NVGs? (forum reports say the beam draws faintly white.) If yes, it is not an IR-only mark.
--   d) Visible in the LITENING in white-hot or black-hot?
--   e) Does the "ground dot" look like a pointer spot? (It must NOT be confused with a target mark.)
--   f) Does any menu item produce an error line in dcs.log ("createInfraRed FAILED")?
--   g) Does a beam with an unattached end in the air draw at all? If not, "up" is dead and "ground" is the fallback.
-- Write the answers into the Results block at the bottom of phase0/README.md.

local TAG = "ARMABRIDGE T8 "
local SRC = "STROBE_JTAC"
local PERIOD, ON = 1.5, 0.15
local TICK = 0.05

local mode = nil          -- nil | {geom=..., len=..., steady=bool, label=...}
local spot = nil
local t0 = 0

local function info(msg) env.info(TAG .. msg) end
local function say(msg) trigger.action.outText("T8 " .. msg, 10); info(msg) end

local function src()
    local u = Unit.getByName(SRC)
    if u and u:isExist() then return u end
    return nil
end

local function target(u, m)
    local p = u:getPoint()
    if m.geom == "ground" then
        local x, z = p.x + 15, p.z
        return {x = x, y = land.getHeight({x = x, y = z}) + 0.2, z = z}
    end
    return {x = p.x, y = p.y + m.len, z = p.z}
end

local function drop()
    if spot then spot:destroy(); spot = nil end
end

local function tick(_, t)
    if not mode then return nil end
    local u = src()
    if not u then say("no unit named " .. SRC); mode = nil; drop(); return nil end
    local lit = mode.steady or (((timer.getTime() - t0) % PERIOD) < ON)
    if lit and not spot then
        local ok, s = pcall(Spot.createInfraRed, u, {x = 0, y = 1, z = 0}, target(u, mode))
        if ok and s then spot = s else say("createInfraRed FAILED: " .. tostring(s)); mode = nil; return nil end
    elseif not lit and spot then
        drop()
    end
    return t + TICK
end

local function start(m)
    drop()
    mode = m
    t0 = timer.getTime()
    say("strobe: " .. m.label)
    timer.scheduleFunction(tick, nil, timer.getTime() + 0.1)
end

local function stop()
    mode = nil
    drop()
    say("strobe OFF")
end

local function smoke()
    local u = src()
    if not u then say("no unit named " .. SRC); return end
    trigger.action.smoke(u:getPoint(), trigger.smokeColor.Green)
    say("green smoke at the JTAC (day reference only)")
end

local function range()
    local u, me = src(), nil
    for _, p in pairs(coalition.getPlayers(coalition.side.BLUE)) do me = p; break end
    if not u or not me then say("need " .. SRC .. " and a player"); return end
    local a, b = u:getPoint(), me:getPoint()
    local d = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
    say(string.format("range to JTAC: %.1f nm (%.0f m), you are %.0f m AGL", d / 1852, d, b.y - land.getHeight({x = b.x, y = b.z})))
end

local root = missionCommands.addSubMenu("Bridge Test 8")
missionCommands.addCommand("Flash, beam up 120 m", root, start, {geom = "up", len = 120, label = "flash, up 120 m"})
missionCommands.addCommand("Flash, beam up 400 m", root, start, {geom = "up", len = 400, label = "flash, up 400 m"})
missionCommands.addCommand("Flash, ground dot 15 m away", root, start, {geom = "ground", label = "flash, ground dot"})
missionCommands.addCommand("Steady, beam up 120 m", root, start, {geom = "up", len = 120, steady = true, label = "steady, up 120 m"})
missionCommands.addCommand("Strobe OFF", root, stop)
missionCommands.addCommand("Range to JTAC", root, range)
missionCommands.addCommand("Green smoke at JTAC", root, smoke)
say("ready. F10 > Bridge Test 8")
