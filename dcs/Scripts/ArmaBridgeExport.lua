--[==[ ArmaBridgeExport.lua  -  own-jet telemetry, DCS -> Arma (design doc 6.1)

Install: copy to  Saved Games\DCS\Scripts\ArmaBridgeExport.lua  and add this ONE line
to the END of  Saved Games\DCS\Scripts\Export.lua  (create the file if it doesn't exist):

    local abOk, abErr = pcall(function() dofile(lfs.writedir() .. [[Scripts\ArmaBridgeExport.lua]]) end)

It chains the previous LuaExport* functions, so Tacview, SRS and others keep working.
Sends `hello` at 1 Hz and `jet` at 30 Hz to 127.0.0.1:49500 (edit HOST/PORT below).
Untested in DCS: written while the PC was away.

AH-64D gun turret: the 30 mm points where the gunner looks, not along the nose. This
script reads the turret's angles from the helicopter's external model and adds them to
`jet` as gaz/gel (degrees, right and up positive), so Arma can put the rounds where the
barrel points. Only the export environment can read model animation values, which is why
this lives here and not in bridge_ms.lua. Nothing is added until its PROFILE below is filled in.

Each aircraft has a PROFILE below: what it has (Apache: gun turret and TADS; A-10C: targeting
pod, its gun fires along the nose) and the numbers for it. Unknown numbers stay nil and nothing
is sent for them; Arma then logs exactly what is missing.

Finding the numbers (once per aircraft, again after a DCS patch):
  1. Set CAL.calibrate = true. Fly the aircraft (on the ground with power on is fine).
  2. Hold still 10 s.
  3. Gun turret (AH-64D, as CPG): full RIGHT stop 5 s, full LEFT 5 s, centre 5 s, full DOWN
     5 s, full UP 5 s, centre.
  4. Sight (AH-64D TADS, A-10C targeting pod): slew to sight.az_ref degrees right of the nose
     (TADS: its azimuth readout; pod: a steerpoint you put at 3 o'clock), hold 5 s; the same left,
     5 s; straight ahead, 5 s; sight.up_ref up and sight.down_ref down, 5 s each.
  5. Laser: fire it for 5 s, stop for 5 s, twice (AH-64D: LRFD trigger second detent; A-10C:
     however you fire the pod's laser).
  6. Open Saved Games\DCS\Logs\ArmaBridgeTurret.log. Its first line is the DCS version: put it in
     that profile's calibrated_for. Below that, every value that changed is listed as
     number=value (c = cockpit). The ones that move only in step 3, 4 or 5 are the numbers.
     If NOTHING moves in step 4 (likely for a pod: it is a separate model), the sight can't be
     read on this aircraft; leave it nil and the bridge says so instead of failing quietly.
  7. Set calibrate = false. Arma's first-night jobs and the [BRG] GUN_PATH / DCS_LASE lines
     check the result.

After a DCS update, `cal` in hello turns "stale" (version differs) or "suspect" (readings out
of range): Arma then places no turret rounds or laser spot and says why.

Countermeasures: every flare or chaff released (LoGetSnares counts going down) is sent as
`cm`, so Arma can put flares in the air where its missiles can see them. Nothing to set up.

Everything this script notices goes to Saved Games\DCS\Logs\ArmaBridgeExport.log (started,
LuaSocket, first update, which profile, calibration state, send errors). Read it first.
]==]

local HOST, PORT, RATE = "127.0.0.1", 49500, 1 / 30

local CAL = { calibrate = false, scan_max = 1000 }   -- calibration log on/off; model values 0..scan_max

-- angles from model values: straight lines through the values read at known angles
local function newSight(az_ref, up_ref, down_ref)
  return {
    az_arg = nil, el_arg = nil,                   -- external model values: unknown until calibrated
    az = { left = -1, centre = 0, right = 1 },    -- model values at -az_ref, 0, +az_ref
    el = { down = -1, centre = 0, up = 1 },       -- model values at -down_ref, 0, +up_ref
    az_ref = az_ref, up_ref = up_ref, down_ref = down_ref,
    az_sign = 1,
    laser_arg = nil,                              -- cockpit value that moves when the laser fires
    laser_on = 0.5,                               -- at or above this = lasing (flip with laser_sign)
    laser_sign = 1,
  }
end

local PROFILES = {
  ["AH-64D_BLK_II"] = {
    calibrated_for = nil,                         -- DCS version the numbers were found on
    turret = {                                    -- M230: 86 each side, 11 up, 60 down
      az_arg = nil, el_arg = nil,
      az = { left = -1, centre = 0, right = 1 },  -- model values at -86, 0, +86 degrees
      el = { down = -1, centre = 0, up = 1 },     -- model values at -60, 0, +11 degrees
      az_deg = 86, down_deg = -60, up_deg = 11,
      az_sign = 1,                                -- -1 if Arma shows the gun on the wrong side
    },
    sight = newSight(90, 20, 30),                 -- TADS: angles read off its readout
  },
  ["A-10C_2"] = {
    calibrated_for = nil,
    turret = nil,                                 -- GAU-8 fires along the nose: nothing to read
    sight = newSight(90, 10, 60),                 -- targeting pod (may not be readable: see step 6)
  },
}
PROFILES["A-10C"] = PROFILES["A-10C_2"]             -- the older A-10C module, same pod
-- tests and tools reach the profiles through this table
ArmaBridgeExportCfg = { PROFILES = PROFILES, CAL = CAL }

package.path = package.path .. ";" .. lfs.currentdir() .. "/LuaSocket/?.lua"
package.cpath = package.cpath .. ";" .. lfs.currentdir() .. "/LuaSocket/?.dll"

local AB = { seq = 0, next_jet = 0, next_hello = 0, cal_next = 0, snares = nil, oor = {}, suspect = false, jets = 0 }

-- Saved Games\DCS\Logs\ArmaBridgeExport.log: proof the script is installed and running
local function note(line)
  local f = lfs and io.open(lfs.writedir() .. [[Logs\ArmaBridgeExport.log]], "a")
  if f then f:write(os.date("%Y-%m-%d %H:%M:%S ") .. line .. "\n"); f:close() end
end

local function dcsVersion()
  if not LoGetVersionInfo then return "" end
  local ok, v = pcall(LoGetVersionInfo)
  if not ok or type(v) ~= "table" then return "" end
  local pv = v.ProductVersion or v.FileVersion
  if type(pv) == "table" then
    local parts = {}
    for i = 1, #pv do parts[i] = tostring(pv[i]) end
    return table.concat(parts, ".")
  end
  return tostring(pv or "")
end

-- a reading outside the calibrated range (plus a quarter) for 30 updates in a row: the numbers
-- no longer fit this DCS (patch, other airframe variant). Latched until the next mission.
local function rangeCheck(key, v, a, b, c)
  local lo, hi = math.min(a, b, c), math.max(a, b, c)
  local m = (hi - lo) * 0.25
  local n = AB.oor[key] or 0
  if v < lo - m or v > hi + m then n = n + 1 else n = math.max(0, n - 1) end
  AB.oor[key] = n
  if n > 30 and not AB.suspect then
    AB.suspect = true
    note("turret/sight readings out of the calibrated range: rerun the calibration")
  end
end

local prevStart, prevAfter, prevStop = LuaExportStart, LuaExportAfterNextFrame, LuaExportStop

-- nan or inf would print as "nan"/"-nan(ind)"/"inf", which isn't JSON: the bridge would drop the whole update
local function f(v, n)
  v = tonumber(v) or 0
  if v ~= v or v == math.huge or v == -math.huge then v = 0 end
  return string.format("%." .. (n or 6) .. "f", v)
end

local function send(s)
  if not AB.udp then return end
  local ok, err = AB.udp:sendto(s, HOST, PORT)
  if not ok then
    AB.sendErrors = (AB.sendErrors or 0) + 1
    if AB.sendErrors == 1 or AB.sendErrors % 1000 == 0 then
      note(string.format("send to %s:%d failed (%s), %d so far: network down, VPN off or wrong HOST", HOST, PORT, tostring(err), AB.sendErrors))
    end
  end
end

local function profileOf(me)
  return me and PROFILES[me.Name]
end

-- model value -> degrees: straight lines through (lo, lo_deg), (mid, 0), (hi, hi_deg)
local function toDeg(v, lo, mid, hi, lo_deg, hi_deg)
  if v >= mid then return hi == mid and 0 or (v - mid) / (hi - mid) * hi_deg end
  return lo == mid and 0 or (v - mid) / (lo - mid) * lo_deg
end

-- ',"gaz":..,"gel":..' for a calibrated turret, else ""
local function turretFields(me)
  local P = profileOf(me)
  local T = P and P.turret
  if not (T and T.az_arg and T.el_arg and LoGetAircraftDrawArgumentValue) then return "" end
  local va, ve = LoGetAircraftDrawArgumentValue(T.az_arg), LoGetAircraftDrawArgumentValue(T.el_arg)
  rangeCheck("gaz", va, T.az.left, T.az.centre, T.az.right)
  rangeCheck("gel", ve, T.el.down, T.el.centre, T.el.up)
  local az = T.az_sign * toDeg(va, T.az.left, T.az.centre, T.az.right, -T.az_deg, T.az_deg)
  local el = toDeg(ve, T.el.down, T.el.centre, T.el.up, T.down_deg, T.up_deg)
  -- the bridge rejects angles past straight back / straight up, so a bad calibration can't drop the whole jet update
  az = math.max(-180, math.min(180, tonumber(az) or 0))
  el = math.max(-90, math.min(90, tonumber(el) or 0))
  return string.format(',"gaz":%s,"gel":%s', f(az, 2), f(el, 2))
end

-- ',"taz":..,"tel":..,"las":..' for a calibrated sight (TADS, pod), else ""
local function sightFields(me)
  local P = profileOf(me)
  local S = P and P.sight
  if not (S and S.az_arg and S.el_arg and LoGetAircraftDrawArgumentValue) then return "" end
  local va, ve = LoGetAircraftDrawArgumentValue(S.az_arg), LoGetAircraftDrawArgumentValue(S.el_arg)
  rangeCheck("taz", va, S.az.left, S.az.centre, S.az.right)
  rangeCheck("tel", ve, S.el.down, S.el.centre, S.el.up)
  local az = S.az_sign * toDeg(va, S.az.left, S.az.centre, S.az.right, -S.az_ref, S.az_ref)
  local el = toDeg(ve, S.el.down, S.el.centre, S.el.up, -S.down_ref, S.up_ref)
  az = math.max(-180, math.min(180, tonumber(az) or 0))
  el = math.max(-90, math.min(90, tonumber(el) or 0))
  local las = false
  if S.laser_arg and GetDevice then
    local ok, dev = pcall(GetDevice, 0)
    local v = ok and dev and dev.get_argument_value and dev:get_argument_value(S.laser_arg)
    if v then las = (v * S.laser_sign) >= (S.laser_on * S.laser_sign) end
  end
  return string.format(',"taz":%s,"tel":%s,"las":%s', f(az, 2), f(el, 2), las and "true" or "false")
end

-- what Arma should make of the turret / sight angles (hello `cal`)
local function calState(me)
  local P = profileOf(me)
  if not P then return "none" end
  local hasT = P.turret and P.turret.az_arg and P.turret.el_arg
  local hasS = P.sight and P.sight.az_arg and P.sight.el_arg
  if not (hasT or hasS) then return "none" end
  if AB.suspect then return "suspect" end
  if not P.calibrated_for then return "unchecked" end
  local v = AB.dver or ""
  if v ~= "" and v ~= P.calibrated_for then return "stale" end
  return "ok"
end

-- one line per aircraft on what this script can and can't send for it
local function describe(me)
  local P = profileOf(me)
  if not P then return "no profile for " .. tostring(me and me.Name) .. ": position and weapons only (gun along the nose, no sight or laser)" end
  local parts = {}
  if P.turret then parts[#parts + 1] = "turret " .. ((P.turret.az_arg and P.turret.el_arg) and "calibrated" or "NOT calibrated (gun rounds logged, not placed)") end
  if P.sight then
    parts[#parts + 1] = "sight " .. ((P.sight.az_arg and P.sight.el_arg) and "calibrated" or "NOT calibrated (no laser spot in Arma)")
    if P.sight.az_arg and not P.sight.laser_arg then parts[#parts + 1] = "laser trigger NOT set" end
  end
  return tostring(me.Name) .. ": " .. table.concat(parts, ", ") .. ", calibration " .. calState(me)
end

-- flares and chaff released since the last look (LoGetSnares counts going down; a rearm just resets)
local function countermeasures(t)
  local s = LoGetSnares and LoGetSnares()
  if type(s) ~= "table" then return end
  local fl, ch = tonumber(s.flare) or 0, tonumber(s.chaff) or 0
  local was = AB.snares
  AB.snares = { flare = fl, chaff = ch }
  if not was then return end
  local df, dc = math.max(0, was.flare - fl), math.max(0, was.chaff - ch)
  if df + dc == 0 then return end
  AB.seq = AB.seq + 1
  send(string.format('{"t":"cm","seq":%d,"ts":%s,"flare":%d,"chaff":%d}', AB.seq, f(t, 3), df, dc))
end

-- calibration: log every external model value that changed since the last look (4 Hz)
local function calibrate(t, me)
  if t < AB.cal_next or not LoGetAircraftDrawArgumentValue then return end
  AB.cal_next = t + 0.25
  if not AB.cal_file then
    AB.cal_file = io.open(lfs.writedir() .. [[Logs\ArmaBridgeTurret.log]], "w")
    if not AB.cal_file then return end
    AB.cal_file:write("ArmaBridge calibration on DCS " .. tostring(AB.dver) .. " (put this in the profile's calibrated_for)\n")
    AB.cal_file:write("time, attitude, then changed model values as number=value (c = cockpit)\n")
  end
  local cur, changed = {}, {}
  for i = 0, CAL.scan_max do
    cur[i] = LoGetAircraftDrawArgumentValue(i)
    local was = AB.cal_prev and AB.cal_prev[i]
    if was and cur[i] and math.abs(cur[i] - was) > 0.002 then changed[#changed + 1] = string.format("%d=%.4f", i, cur[i]) end
  end
  AB.cal_prev = cur
  -- cockpit model values (switches, triggers), marked c
  local ok, dev = pcall(function() return GetDevice and GetDevice(0) end)
  if ok and dev and dev.get_argument_value then
    local cc = {}
    for i = 0, CAL.scan_max do
      local v = dev:get_argument_value(i)
      cc[i] = v
      local was = AB.cal_cprev and AB.cal_cprev[i]
      if was and v and math.abs(v - was) > 0.002 then changed[#changed + 1] = string.format("c%d=%.4f", i, v) end
    end
    AB.cal_cprev = cc
  end
  AB.cal_file:write(string.format("t=%.2f %s hdg=%.1f pitch=%.1f bank=%.1f | %s\n", t, tostring(me.Name),
    math.deg(me.Heading or 0), math.deg(me.Pitch or 0), math.deg(me.Bank or 0), table.concat(changed, " ")))
  AB.cal_file:flush()
end

function LuaExportStart()
  if prevStart then pcall(prevStart) end
  local ok, socket = pcall(require, "socket")
  if ok then
    AB.udp = socket.udp()
    AB.udp:settimeout(0)
  end
  AB.dver, AB.suspect, AB.oor, AB.jets = dcsVersion(), false, {}, 0
  note(string.format("started: DCS %s, sending to %s:%d, LuaSocket %s", AB.dver, HOST, PORT, ok and "ok" or "MISSING (nothing can be sent)"))
end

-- a JSON string body: quotes and backslashes escaped (a pilot name with a " would break the update)
local function js(v)
  return (tostring(v):gsub('[\\"]', '\\%0'):gsub("%c", " "))
end

local function abAfterNextFrame()
  local t = LoGetModelTime and LoGetModelTime() or 0
  if t >= AB.next_hello then
    AB.next_hello = t + 1
    local me = LoGetSelfData and LoGetSelfData()
    AB.seq = AB.seq + 1
    local cal = calState(me)
    local d = me and describe(me) or "no aircraft (menu, spectator or dead)"
    if d ~= AB.lastDescribe then
      AB.lastDescribe = d
      note(d)
    end
    send(string.format('{"t":"hello","seq":%d,"ts":%s,"ver":"1","map":"%s","pilot":"%s","airframe":"%s","dver":"%s","cal":"%s"}',
      AB.seq, f(t, 3), "",   -- map: the export environment can't see it; bridge_ms.lua sends it as `mission`
      js(LoGetPilotName and LoGetPilotName() or "?"), js(me and me.Name or "?"), js(AB.dver or ""), cal))
  end
  if t < AB.next_jet then return end
  AB.next_jet = t + RATE
  local me = LoGetSelfData and LoGetSelfData()
  if not me then return end
  if CAL.calibrate then calibrate(t, me) end
  countermeasures(t)
  local v = LoGetVectorVelocity() or { x = 0, y = 0, z = 0 }   -- x north, y up, z east
  local mech = LoGetMechInfo and LoGetMechInfo() or {}
  local gear = mech.gear and mech.gear.value or 0
  local flaps = mech.flaps and mech.flaps.value or 0
  local agl = LoGetAltitudeAboveGroundLevel and LoGetAltitudeAboveGroundLevel() or 0
  AB.seq = AB.seq + 1
  send(string.format(
    '{"t":"jet","seq":%d,"ts":%s,"lat":%s,"lon":%s,"agl":%s,"hdg":%s,"pitch":%s,"bank":%s,"vel":[%s,%s,%s],"gear":%s,"flaps":%s,"alt":%s,"ab":0%s}',
    AB.seq, f(t, 3), f(me.LatLongAlt.Lat, 7), f(me.LatLongAlt.Long, 7), f(agl, 2),
    f(me.Heading, 5), f(me.Pitch, 5), f(me.Bank, 5), f(v.x, 2), f(v.z, 2), f(v.y, 2), f(gear, 2), f(flaps, 2), f(me.LatLongAlt.Alt or 0, 1),
    turretFields(me) .. sightFields(me)))
  AB.jets = AB.jets + 1
  if AB.jets == 1 then note("first update sent (" .. tostring(me.Name) .. ")") end
end

-- the other export scripts (SRS, Tacview...) run first and never see our errors; ours are
-- logged in ArmaBridgeExport.log (first, then every 1000th) instead of only spamming dcs.log
function LuaExportAfterNextFrame()
  if prevAfter then pcall(prevAfter) end
  local ok, err = pcall(abAfterNextFrame)
  if not ok then
    AB.errors = (AB.errors or 0) + 1
    if AB.errors == 1 or AB.errors % 1000 == 0 then note("error in the export (" .. AB.errors .. " so far, still running): " .. tostring(err)) end
  end
end

function LuaExportStop()
  if prevStop then pcall(prevStop) end
  if AB.udp then AB.udp:close(); AB.udp = nil end
  if AB.cal_file then AB.cal_file:close(); AB.cal_file = nil end
end
