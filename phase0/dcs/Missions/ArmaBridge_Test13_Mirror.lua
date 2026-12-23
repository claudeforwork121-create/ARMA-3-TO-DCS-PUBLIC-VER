-- Phase 0 / Test 13: do mirrored Arma units move smoothly in DCS? (no Arma needed)
--
-- The bridge steers each mirrored unit with a fresh route twice a second toward where Arma says
-- it will be 1.5 s later (bridge_ms.lua C.unit). Whether DCS's ground AI follows that smoothly,
-- or stops and starts each time, only DCS can show. This plays a made-up Arma soldier walking,
-- running and stopping on a square, and a made-up car driving a loop, through the REAL bridge code,
-- and measures how far the DCS units are from where Arma has them.
--
-- Setup (Mission Editor, any map, Caucasus is fine):
--   1. Place your aircraft in the air, or on a pad, within 3 km of a flat open area. Run the test
--      once in the A-10C II (targeting pod) and once in the AH-64D (TADS): both must see them.
--   2. Place a trigger zone named MIRROR_TEST on the flat area (radius doesn't matter).
--   3. Triggers: MISSION START -> DO SCRIPT FILE -> bridge_ms.lua,
--                then MISSION START -> DO SCRIPT FILE -> this file.
--   4. Look at the zone through the targeting pod / TADS and watch for 3 minutes.
-- Results: on screen every 10 s, and Saved Games\DCS\Logs\dcs.log (search ARMABRIDGE T13).
--
-- What to report back:
--   * the "error" lines: average and worst distance between each DCS unit and the Arma track
--   * whether the soldier's walk looked continuous on the pod, or stopped / stuttered at each update
--   * "respawn" counts (each one is a visible jump)
--   * any "unit type ... failed" line in dcs.log (a type name in UNIT_TYPES to fix)

local TAG = "ARMABRIDGE T13 "
local B = ArmaBridge
local function info(m) env.info(TAG .. m) end
local function say(m, t) trigger.action.outText(m, t or 10) end

if not (B and B.cmd) then
  say("Test 13: load bridge_ms.lua before this file")
  return
end
local zone = trigger.misc.getZone("MIRROR_TEST")
if not zone then
  say("Test 13: place a trigger zone named MIRROR_TEST")
  return
end
local c = zone.point

-- made-up Arma tracks, DCS x/z metres around the zone centre. Returns position, velocity.
local function soldier(t)
  -- 40 m square: walk 1.5 m/s, then run 4 m/s, then stand 10 s, repeat (about 70 s a lap)
  local legs = { { 1.5, 40 }, { 1.5, 40 }, { 4, 40 }, { 4, 40 }, { 0, 10 } }
  local corners = { { 0, 0 }, { 40, 0 }, { 40, 40 }, { 0, 40 }, { 0, 0 } }
  local lap = 0
  for _, l in ipairs(legs) do lap = lap + (l[1] > 0 and l[2] / l[1] or l[2]) end
  local s = t % lap
  for i, l in ipairs(legs) do
    local dur = l[1] > 0 and l[2] / l[1] or l[2]
    if s <= dur then
      local a, b = corners[i], corners[math.min(i + 1, #corners)]
      if l[1] == 0 then return { x = c.x + a[1], z = c.z + a[2] }, { x = 0, z = 0 } end
      local f = s / dur
      local vx, vz = (b[1] - a[1]) / dur, (b[2] - a[2]) / dur
      return { x = c.x + a[1] + (b[1] - a[1]) * f, z = c.z + a[2] + (b[2] - a[2]) * f }, { x = vx, z = vz }
    end
    s = s - dur
  end
  return { x = c.x, z = c.z }, { x = 0, z = 0 }
end
local function car(t)
  -- 150 m circle at 12 m/s
  local r, w = 150, 12 / 150
  local a = t * w
  return { x = c.x + 200 + r * math.cos(a), z = c.z + r * math.sin(a) }, { x = -r * w * math.sin(a), z = r * w * math.cos(a) }
end

local tracks = { { id = 900001, kind = "inf_rifle", side = "red", fn = soldier }, { id = 900002, kind = "car", side = "red", fn = car } }
local stats = {}
for _, tr in ipairs(tracks) do stats[tr.id] = { n = 0, sum = 0, worst = 0, respawns = 0 } end
local t0 = timer.getTime()
local lead = B.cfg.unit_lead_s

-- a visible jump = the bridge re-spawned the unit (its record changes); counted in sendFor
local function sendFor(tr, t)
  local p, v = tr.fn(t)
  local lat, lon = coord.LOtoLL({ x = p.x, y = 0, z = p.z })
  local llat, llon = coord.LOtoLL({ x = p.x + v.x * lead, y = 0, z = p.z + v.z * lead })
  local before = B.units[tr.id]
  B.cmd({ t = "unit", id = tr.id, side = tr.side, kind = tr.kind, lat = lat, lon = lon, llat = llat, llon = llon,
          hdg = math.deg(math.atan2(v.z, v.x)) })
  local after = B.units[tr.id]
  if before and after ~= before then stats[tr.id].respawns = stats[tr.id].respawns + 1 end
end

-- Arma's side: 2 updates a second, like bridge_cfg unit_hz
local function tickSend(_, now)
  local t = now - t0
  if t > 200 then return nil end
  for _, tr in ipairs(tracks) do sendFor(tr, t) end
  return now + 0.5
end
-- measure 10 times a second: DCS unit vs where Arma has it right now
local function tickMeasure(_, now)
  local t = now - t0
  if t > 200 then return nil end
  if t > 5 then
    for _, tr in ipairs(tracks) do
      local u = B.units[tr.id]
      local g = u and Group.getByName(u.name)
      local un = g and g:getUnit(1)
      if un and un:isExist() then
        local q = un:getPoint()
        local p = tr.fn(t)
        local e = math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2)
        local s = stats[tr.id]
        s.n, s.sum, s.worst = s.n + 1, s.sum + e, math.max(s.worst, e)
      end
    end
  end
  return now + 0.1
end
local function tickReport(_, now)
  local lines = {}
  for _, tr in ipairs(tracks) do
    local s = stats[tr.id]
    local line = string.format("%s: error avg %.1f m, worst %.1f m, respawns %d", tr.kind, s.n > 0 and s.sum / s.n or -1, s.worst, s.respawns)
    lines[#lines + 1] = line
    info(line)
  end
  say("Bridge Test 13 (mirrored units)\n" .. table.concat(lines, "\n"), 9)
  if now - t0 > 200 then return nil end
  return now + 10
end

timer.scheduleFunction(tickSend, nil, timer.getTime() + 1)
timer.scheduleFunction(tickMeasure, nil, timer.getTime() + 1)
timer.scheduleFunction(tickReport, nil, timer.getTime() + 10)
say("Bridge Test 13: a soldier walks, runs and stops on a 40 m square; a car drives a 150 m circle 200 m east of the zone. Watch them on the pod.", 15)
