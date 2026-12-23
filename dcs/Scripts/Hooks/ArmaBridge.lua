--[[ Hooks/ArmaBridge.lua  -  network relay for "hook" transport (design doc 6.2)

Only needed if the mission environment can't use LuaSocket itself (bridge_ms.lua
logs "transport = hook"). Install to  Saved Games\DCS\Scripts\Hooks\ArmaBridge.lua.

Every ~33 ms:
  1. pull queued messages from the mission (ArmaBridge.drain) and send them to Arma
  2. read Arma -> DCS datagrams and hand them to ArmaBridge.cmd in the mission

HOW the hook reaches the mission scripting environment is exactly what Phase 0
Test 1 measures. Set DRAIN and PUSH below to the variant that worked there.
Untested in DCS: written while the PC was away.
]]

local HOST, PORT_OUT, PORT_IN = "127.0.0.1", 49500, 49501

-- Variant A (default): the 'mission' state can see the scripting globals.
local DRAIN = "return ArmaBridge and ArmaBridge.drain and ArmaBridge.drain() or ''"
local PUSH = "ArmaBridge.cmd(%s)"
-- Variant B: only a_do_script reaches the scripting env (no return value), e.g.
--   PUSH = "a_do_script([[ArmaBridge.cmd(%s)]])"   and drain through a file or flag.

package.path = package.path .. ";" .. lfs.currentdir() .. "/LuaSocket/?.lua"
package.cpath = package.cpath .. ";" .. lfs.currentdir() .. "/LuaSocket/?.dll"
local socket = require("socket")

local H = { next = 0, out = nil, inp = nil, sent = 0, recv = 0 }

local function lua_literal(v)
  local t = type(v)
  if t == "number" then return string.format("%.10g", v)
  elseif t == "boolean" then return v and "true" or "false"
  elseif t == "string" then return string.format("%q", v)
  elseif t == "table" then
    local parts = {}
    for k, x in pairs(v) do
      local key = type(k) == "number" and ("[" .. k .. "]") or ("[" .. string.format("%q", k) .. "]")
      parts[#parts + 1] = key .. "=" .. lua_literal(x)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return "nil"
end

function H.onSimulationStart()
  H.out = socket.udp(); H.out:settimeout(0)
  H.inp = socket.udp(); H.inp:settimeout(0)
  local okb, err = H.inp:setsockname("*", PORT_IN)
  if okb then
    log.write("ArmaBridge", log.INFO, "hook started")
  else
    -- e.g. the mission script bound it first (direct mode): then that path receives instead
    log.write("ArmaBridge", log.WARNING, "hook can't listen on " .. PORT_IN .. " (" .. tostring(err) .. "): Arma -> DCS goes through the mission script if it bound it, else nowhere")
    H.inp:close(); H.inp = nil
  end
end

function H.onSimulationStop()
  if H.out then H.out:close() end
  if H.inp then H.inp:close() end
  H.out, H.inp = nil, nil
  log.write("ArmaBridge", log.INFO, string.format("hook stopped: sent %d, received %d", H.sent, H.recv))
end

local frameErrors = 0
local function frame()
  if not H.out then return end
  local now = DCS.getModelTime()
  if now < H.next then return end
  H.next = now + 0.033
  -- 1. mission -> Arma
  local s, ok = net.dostring_in("mission", DRAIN)
  if s and s ~= "" and ok ~= false then
    for line in string.gmatch(s, "[^\n]+") do
      H.out:sendto(line, HOST, PORT_OUT)
      H.sent = H.sent + 1
    end
  end
  -- 2. Arma -> mission
  for _ = 1, (H.inp and 50 or 0) do
    local data = H.inp:receive()
    if not data then break end
    local okj, m = pcall(net.json2lua, data)
    if not okj then m = nil end
    if type(m) == "table" then
      net.dostring_in("mission", string.format(PUSH, lua_literal(m)))
      H.recv = H.recv + 1
    end
  end
end

-- an error here would repeat every frame in dcs.log: logged first, then every 1000th
function H.onSimulationFrame()
  local ok, err = pcall(frame)
  if not ok then
    frameErrors = frameErrors + 1
    if frameErrors == 1 or frameErrors % 1000 == 0 then
      log.write("ArmaBridge", log.ERROR, "hook frame failed (" .. frameErrors .. " so far, still running): " .. tostring(err))
    end
  end
end

DCS.setUserCallbacks(H)
