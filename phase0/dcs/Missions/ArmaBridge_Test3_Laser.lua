-- Phase 0 / Test 3: does a scripted laser spot guide a real GBU-12, and does the
-- source unit need line of sight to the target?
--
-- Setup (Mission Editor, Caucasus):
--   1. Player A-10C II with GBU-12s, laser code on the bombs left at 1688 (default).
--   2. A RED ground vehicle on flat ground. Unit name:  TARGET
--   3. A BLUE infantry unit 2-5 km away WITH a clear view of TARGET. Unit name:  JTAC_LOS
--   4. A BLUE infantry unit hidden behind a ridge/hill from TARGET. Unit name:  JTAC_NOLOS
--      (set both JTAC units to Hold Fire / invisible to AI if you like)
--   5. Triggers: MISSION START -> DO SCRIPT FILE -> this file.
--   6. In flight, use the F10 radio menu "Bridge Test 3".
-- Results: on-screen + dcs.log (search ARMABRIDGE T3).
--
-- Things to check:
--   a) "Lase (LOS proxy)": does your TGP pick up the spot with LSS 1688? Does a GBU-12 hit?
--   b) "Lase (NO-LOS proxy)": same questions. If this works, LOS doesn't matter.
--   c) "Shift spot 50 m N": does the TGP spot move, and does a bomb in flight follow?
--   d) "IR pointer": visible through NVGs?
--   e) "Smoke": green smoke at the target?

local TAG = "ARMABRIDGE T3 "
local CODE = 1688
local spot = nil
local irSpot = nil
local offsetN = 0

local function info(msg) env.info(TAG .. msg) end
local function say(msg) trigger.action.outText("T3 " .. msg, 10); info(msg) end

local function unitPoint(name)
    local u = Unit.getByName(name)
    if not u or not u:isExist() then return nil end
    return u:getPoint(), u
end

local function targetPoint()
    local p = unitPoint("TARGET")
    if not p then return nil end
    return {x = p.x + offsetN, y = land.getHeight({x = p.x + offsetN, y = p.z}) + 1.0, z = p.z}
end

local function stopLaser()
    if spot then spot:destroy(); spot = nil end
end

local function lase(proxyName)
    stopLaser()
    local tp = targetPoint()
    local _, src = unitPoint(proxyName)
    if not tp or not src then say("missing TARGET or " .. proxyName); return end
    local eye = src:getPoint(); eye.y = eye.y + 1.8
    local vis = land.isVisible(eye, tp)
    local ok, s = pcall(Spot.createLaser, src, {x = 0, y = 1.8, z = 0}, tp, CODE)
    if ok and s then
        spot = s
        say(string.format("lasing from %s, code %d, terrain LOS=%s", proxyName, CODE, tostring(vis)))
    else
        say("createLaser FAILED: " .. tostring(s))
    end
end

local function shift()
    offsetN = offsetN + 50
    if spot then
        local tp = targetPoint()
        spot:setPoint(tp)
        say("spot moved, now " .. offsetN .. " m north of TARGET")
    else
        say("no laser on; offset now " .. offsetN .. " m")
    end
end

local function resetOffset()
    offsetN = 0
    if spot then spot:setPoint(targetPoint()) end
    say("offset reset to TARGET")
end

local function ir()
    if irSpot then irSpot:destroy(); irSpot = nil; say("IR off"); return end
    local tp = targetPoint()
    local _, src = unitPoint("JTAC_LOS")
    if not tp or not src then say("missing TARGET or JTAC_LOS"); return end
    local ok, s = pcall(Spot.createInfraRed, src, {x = 0, y = 1.8, z = 0}, tp)
    if ok and s then irSpot = s; say("IR pointer on TARGET (toggle again to stop)")
    else say("createInfraRed FAILED: " .. tostring(s)) end
end

local function smoke()
    local tp = targetPoint()
    if not tp then say("missing TARGET"); return end
    trigger.action.smoke(tp, trigger.smokeColor.Green)
    say("green smoke on TARGET")
end

local menu = missionCommands.addSubMenu("Bridge Test 3")
missionCommands.addCommand("Lase (LOS proxy)", menu, lase, "JTAC_LOS")
missionCommands.addCommand("Lase (NO-LOS proxy)", menu, lase, "JTAC_NOLOS")
missionCommands.addCommand("Shift spot 50 m N", menu, shift)
missionCommands.addCommand("Reset spot to TARGET", menu, resetOffset)
missionCommands.addCommand("Laser off", menu, function() stopLaser(); say("laser off") end)
missionCommands.addCommand("IR pointer on/off", menu, ir)
missionCommands.addCommand("Green smoke", menu, smoke)

say("Test 3 (laser) loaded. F10 > Bridge Test 3. Code " .. CODE)
