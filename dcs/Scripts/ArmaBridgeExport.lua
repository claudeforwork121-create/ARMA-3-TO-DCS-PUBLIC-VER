--[==[ ArmaBridgeExport.lua  -  own-jet telemetry, DCS -> Arma (design doc 6.1)

Install: copy to  Saved Games\DCS\Scripts\ArmaBridgeExport.lua  and add this ONE line
to the END of  Saved Games\DCS\Scripts\Export.lua  (create the file if it doesn't exist):

    local abOk, abErr = pcall(function() dofile(lfs.writedir() .. [[Scripts\ArmaBridgeExport.lua]]) end)

It chains the previous LuaExport* functions, so Tacview, SRS and others keep working.
Sends `hello` at 1 Hz and `jet` at 30 Hz to 127.0.0.1:49500 (edit HOST/PORT below).
Untested in DCS: written while the PC was away.
]==]

local HOST, PORT, RATE = "127.0.0.1", 49500, 1 / 30

package.path = package.path .. ";" .. lfs.currentdir() .. "/LuaSocket/?.lua"
package.cpath = package.cpath .. ";" .. lfs.currentdir() .. "/LuaSocket/?.dll"

local AB = { seq = 0, next_jet = 0, next_hello = 0 }

local prevStart, prevAfter, prevStop = LuaExportStart, LuaExportAfterNextFrame, LuaExportStop

-- nan or inf would print as "nan"/"-nan(ind)"/"inf", which isn't JSON: the bridge would drop the whole update
local function f(v, n)
  v = tonumber(v) or 0
  if v ~= v or v == math.huge or v == -math.huge then v = 0 end
  return string.format("%." .. (n or 6) .. "f", v)
end

-- a string for inside JSON quotes: \ and " escaped, control characters dropped
local function js(v)
  return (tostring(v):gsub('[\\"]', '\\%0'):gsub("%c", " "))
end

local function send(s)
  if AB.udp then AB.udp:sendto(s, HOST, PORT) end
end

function LuaExportStart()
  if prevStart then pcall(prevStart) end
  local ok, socket = pcall(require, "socket")
  if ok then
    AB.udp = socket.udp()
    AB.udp:settimeout(0)
  end
end

local function abAfterNextFrame()
  local t = LoGetModelTime and LoGetModelTime() or 0
  if t >= AB.next_hello then
    AB.next_hello = t + 1
    local me = LoGetSelfData and LoGetSelfData()
    AB.seq = AB.seq + 1
    -- pilot and airframe escaped: a quote or backslash in a callsign made the JSON invalid, so the
    -- DLL refused the hello. The export environment can't see the map; bridge_ms.lua knows it.
    send(string.format('{"t":"hello","seq":%d,"ts":%s,"ver":"1","map":"%s","pilot":"%s","airframe":"%s"}',
      AB.seq, f(t, 3), "",
      js(LoGetPilotName and LoGetPilotName() or "?"), js(me and me.Name or "?")))
  end
  if t < AB.next_jet then return end
  AB.next_jet = t + RATE
  local me = LoGetSelfData and LoGetSelfData()
  if not me then return end
  local v = LoGetVectorVelocity() or { x = 0, y = 0, z = 0 }   -- x north, y up, z east
  local mech = LoGetMechInfo and LoGetMechInfo() or {}
  local gear = mech.gear and mech.gear.value or 0
  local flaps = mech.flaps and mech.flaps.value or 0
  local agl = LoGetAltitudeAboveGroundLevel and LoGetAltitudeAboveGroundLevel() or 0
  AB.seq = AB.seq + 1
  send(string.format(
    '{"t":"jet","seq":%d,"ts":%s,"lat":%s,"lon":%s,"agl":%s,"hdg":%s,"pitch":%s,"bank":%s,"vel":[%s,%s,%s],"gear":%s,"flaps":%s,"ab":0}',
    AB.seq, f(t, 3), f(me.LatLongAlt.Lat, 7), f(me.LatLongAlt.Long, 7), f(agl, 2),
    f(me.Heading, 5), f(me.Pitch, 5), f(me.Bank, 5), f(v.x, 2), f(v.z, 2), f(v.y, 2), f(gear, 2), f(flaps, 2)))
end

-- the other export scripts (SRS, Tacview...) run first and never see our errors; ours are
-- logged once in dcs.log (then every 1000th) instead of an error every frame
function LuaExportAfterNextFrame()
  if prevAfter then pcall(prevAfter) end
  local ok, err = pcall(abAfterNextFrame)
  if not ok then
    AB.errors = (AB.errors or 0) + 1
    if (AB.errors == 1 or AB.errors % 1000 == 0) and log and log.write then
      log.write("ArmaBridge", log.ERROR, "error in the export (" .. AB.errors .. " so far, still running): " .. tostring(err))
    end
  end
end

function LuaExportStop()
  if prevStop then pcall(prevStop) end
  if AB.udp then AB.udp:close(); AB.udp = nil end
end
