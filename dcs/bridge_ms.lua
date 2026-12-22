--[[ bridge_ms.lua  -  DCS mission side of the DCS-Arma bridge (Phase 1)

Load it from the mission: Triggers > MISSION START > DO SCRIPT FILE > bridge_ms.lua
(after ArmaBridge_OpsGraphics.lua if you use it).

What it does (design doc 6.3):
  * tracks the pilot's weapons (S_EVENT_SHOT) and sends wshot / wpos (10 Hz) / wimp
  * sends gun on/off (S_EVENT_SHOOTING_START/END) and jetdead
  * applies Arma -> DCS commands: laser, laseroff, ir, iroff, smoke, unit, unitgone,
    static, hit, notice

Transport, picked automatically:
  * "direct": the mission environment can `require` LuaSocket (MissionScripting.lua
    de-sanitised for require/package). Sends and receives UDP itself.
  * "hook":   it can't. Messages queue in ArmaBridge.drain() and commands come in
    through ArmaBridge.cmd(); Scripts/Hooks/ArmaBridge.lua does the network part.
  Phase 0 Test 1 tells you which one works on your install.

The JTAC laser needs a source unit: place a blue infantry unit named JTAC_PROXY
anywhere in the mission (late activation off, hidden on the map).
Untested in DCS: written while the PC was away.
]]

ArmaBridge = ArmaBridge or {}
local B = ArmaBridge

B.cfg = B.cfg or {
  host = "127.0.0.1",
  port_out = 49500,         -- DCS -> Arma
  port_in = 49501,          -- Arma -> DCS (direct mode only)
  pilot_unit = nil,         -- unit name; nil = first human player in a blue aircraft
  jtac_proxy = "JTAC_PROXY",
  weapon_rate = 0.1,        -- s between wpos updates
  -- IR strobe for the JTAC's own position (Vol 10 s7). UNTESTED in DCS: see phase0 Test 8.
  strobe_geom = "up",       -- "up": beam straight up from the JTAC; "ground": spot on the ground 15 m away
  strobe_len_m = 120,       -- beam length for "up"
  strobe_period = 1.5,      -- s per flash cycle
  strobe_on = 0.15,         -- s lit per cycle
  strobe_timeout = 4,       -- s without a refresh from Arma before the strobe is dropped (stale mark = fratricide risk)
  strobe_max = 4,
  strobe_tick = 0.05,
  debug = false,
}

B.seq = 0
B.queue = {}
B.weapons = {}
B.spots = {}
B.strobes = {}
B.strobeN = 0
B.units = {}
B.mode = "hook"

local function log(s) env.info("[ArmaBridge] " .. tostring(s)) end

-- ------------------------------------------------------------------ JSON (encode only)

local function esc(s)
  return (tostring(s):gsub('[%c"\\]', function(c)
    if c == '"' then return '\\"' elseif c == "\\" then return "\\\\"
    elseif c == "\n" then return "\\n" else return string.format("\\u%04x", c:byte()) end
  end))
end

local function enc(v)
  local t = type(v)
  if t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "0" end
    if math.floor(v) == v and math.abs(v) < 1e15 then return string.format("%d", v) end
    return string.format("%.10g", v)   -- 10 significant digits: lat/lon to about 1 cm (7 gave about 1 m)
  elseif t == "string" then return '"' .. esc(v) .. '"'
  elseif t == "boolean" then return v and "true" or "false"
  elseif t == "table" then
    if #v > 0 or next(v) == nil then
      local parts = {}
      for i = 1, #v do parts[i] = enc(v[i]) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = '"' .. esc(k) .. '":' .. enc(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return "null"
end
B.json = enc

-- ------------------------------------------------------------------ transport

function B.emit(msg)
  B.seq = B.seq + 1
  msg.seq = B.seq
  msg.ts = timer.getTime()
  local s = enc(msg)
  if B.mode == "direct" and B.udp then
    B.udp:sendto(s, B.cfg.host, B.cfg.port_out)
  else
    B.queue[#B.queue + 1] = s
    if #B.queue > 2000 then table.remove(B.queue, 1) end
  end
end

-- hook mode: return everything queued, newline-separated, and clear the queue
function B.drain()
  if #B.queue == 0 then return "" end
  local s = table.concat(B.queue, "\n")
  B.queue = {}
  return s
end

-- ------------------------------------------------------------------ helpers

local function ll(p)
  local lat, lon, alt = coord.LOtoLL(p)
  return lat, lon, alt
end

local function agl(p)
  return p.y - land.getHeight({ x = p.x, y = p.z })
end

local function pilot()
  local found = nil
  if B.cfg.pilot_unit then
    found = Unit.getByName(B.cfg.pilot_unit)
  else
    for _, u in ipairs(coalition.getPlayers(coalition.side.BLUE) or {}) do
      if u and u:isExist() and u:getDesc().category == Unit.Category.AIRPLANE then found = u; break end
    end
  end
  -- remembered: when the aircraft dies it can drop out of the player list before the event arrives
  if found then pcall(function() B.lastPilotName = found:getName() end) end
  return found
end
B.pilot = pilot

-- was this the pilot's aircraft? Works for a unit that is dead or already gone.
local function wasPilot(u)
  if not u then return false end
  local ok, n = pcall(function() return u:getName() end)
  if not ok or not n then return false end
  pilot()
  return n == (B.cfg.pilot_unit or B.lastPilotName)
end

local function isPilot(u)
  local p = pilot()
  return p ~= nil and u ~= nil and u:isExist() and u:getName() == p:getName()
end

local function wcat(w)
  local d = w:getDesc() or {}
  local c = d.category
  if c == Weapon.Category.BOMB then return "bomb"
  elseif c == Weapon.Category.MISSILE then return "missile"
  elseif c == Weapon.Category.ROCKET then return "rocket"
  elseif c == Weapon.Category.SHELL then return "shell" end
  return "other"
end

-- ------------------------------------------------------------------ weapons


-- DCS stops rescheduling a timer function the first time it throws: that loop would be gone for
-- the rest of the mission with one line in dcs.log. Each loop runs inside this instead: the error
-- is logged (first, then every 100th), shown once, and the loop carries on.
B.loopErrors = {}
local function guarded(name, f)
  return function(a, t)
    local ok, r = pcall(f, a, t)
    if ok then return r end
    local n = (B.loopErrors[name] or 0) + 1
    B.loopErrors[name] = n
    if n == 1 or n % 100 == 0 then log("loop " .. name .. " failed (" .. n .. " so far, still running): " .. tostring(r)) end
    if n == 1 then trigger.action.outTextForCoalition(coalition.side.BLUE, "Arma bridge: the " .. name .. " loop hit an error (see dcs.log); it keeps running", 10) end
    return (t or timer.getTime()) + 1
  end
end
B.guarded = guarded

local H = {}
function H:onEvent(e)
  if e.id == world.event.S_EVENT_SHOT and isPilot(e.initiator) and e.weapon then
    local w = e.weapon
    local id = tonumber(w.id_) or (B.seq + 100000)
    local p = w:getPoint()
    local lat, lon = ll(p)
    local typ = w:getTypeName()
    B.weapons[id] = { obj = w, type = typ, last = { lat = lat, lon = lon } }
    B.emit({ t = "wshot", id = id, type = typ, cat = wcat(w), lat = lat, lon = lon, agl = agl(p) })
    if B.cfg.debug then log("shot " .. typ) end
  elseif e.id == world.event.S_EVENT_SHOOTING_START and isPilot(e.initiator) then
    B.emit({ t = "gun", on = true, type = e.weapon_name or "GAU8" })
  elseif e.id == world.event.S_EVENT_SHOOTING_END and isPilot(e.initiator) then
    B.emit({ t = "gun", on = false, type = e.weapon_name or "GAU8" })
  elseif (e.id == world.event.S_EVENT_DEAD or e.id == world.event.S_EVENT_CRASH or e.id == world.event.S_EVENT_PILOT_DEAD)
      and wasPilot(e.initiator) then
    -- DEAD, CRASH and PILOT_DEAD can all come for one loss: Arma hears it once
    local now = timer.getTime()
    if now - (B.deadAt or -100) > 5 then
      B.deadAt = now
      B.emit({ t = "jetdead", cause = tostring(e.id) })
    end
  end
end

function B.tickWeapons(_, t)
  for id, wt in pairs(B.weapons) do
    local w = wt.obj
    if w and w:isExist() then
      local p = w:getPoint()
      local v = w:getVelocity()
      local lat, lon = ll(p)
      wt.last = { lat = lat, lon = lon }
      B.emit({ t = "wpos", id = id, lat = lat, lon = lon, agl = agl(p), vel = { v.x, v.z, v.y } })
    else
      B.emit({ t = "wimp", id = id, type = wt.type, lat = wt.last.lat, lon = wt.last.lon })
      B.weapons[id] = nil
    end
  end
  return t + B.cfg.weapon_rate
end

-- ------------------------------------------------------------------ commands from Arma

local SMOKE = { green = 0, red = 1, white = 2, orange = 3, blue = 4 }

local UNIT_TYPES = {
  red  = { inf_team = "Infantry AK", apc = "BTR-80", ifv = "BMP-2", tank = "T-72B", truck = "Ural-375",
           aaa = "ZSU-23-4 Shilka", shorad = "Strela-10M3", sam = "Osa 9A33 ln", sam_manpads = "SA-18 Igla manpad" },
  blue = { inf_team = "Soldier M4", apc = "M-113", ifv = "M-2 Bradley", tank = "M-1 Abrams", truck = "M 818" },
}

local function pt(m)
  local p = coord.LLtoLO(m.lat, m.lon, 0)
  p.y = land.getHeight({ x = p.x, y = p.z })
  return p
end

local C = {}

-- DCS accepts laser codes 1111-1788 (Hoggit, Spot.createLaser). Real codes also
-- never use 0 or 9. An invalid code falls back to 1688 and the pilot is told,
-- so the bomb code and the spot never disagree silently.
local DEFAULT_CODE = 1688
function B.validCode(c)
  c = tonumber(c)
  if not c or c ~= math.floor(c) or c < 1111 or c > 1788 then return false end
  return not tostring(c):find("[09]")
end

function C.laser(m)
  local src = Unit.getByName(B.cfg.jtac_proxy)
  if not src then log("no " .. B.cfg.jtac_proxy .. " unit for the laser"); return end
  if not B.validCode(m.code) then
    local msg = "JTAC laser code " .. tostring(m.code) .. " is not valid in DCS; lasing on " .. DEFAULT_CODE
    log(msg)
    if not B.badCodeWarned then
      trigger.action.outTextForCoalition(coalition.side.BLUE, msg, 15)
      B.badCodeWarned = true
    end
    m.code = DEFAULT_CODE
  else
    B.badCodeWarned = nil
  end
  local p = pt(m)
  local s = B.spots[m.id or "jtac"]
  if s and s.kind == "laser" then
    s.spot:setPoint(p)
    if s.code ~= m.code then s.spot:setCode(m.code); s.code = m.code end
  else
    if s then s.spot:destroy() end
    B.spots[m.id or "jtac"] = { kind = "laser", code = m.code, spot = Spot.createLaser(src, { x = 0, y = 2, z = 0 }, p, m.code) }
  end
end

function C.laseroff(m)
  local s = B.spots[m.id or "jtac"]
  if s and s.kind == "laser" then s.spot:destroy(); B.spots[m.id or "jtac"] = nil end
end

function C.ir(m)
  local src = Unit.getByName(B.cfg.jtac_proxy)
  if not src then return end
  local key = (m.id or "jtac") .. "_ir"
  local p = pt(m)
  local s = B.spots[key]
  if s then s.spot:setPoint(p)
  else B.spots[key] = { kind = "ir", spot = Spot.createInfraRed(src, { x = 0, y = 2, z = 0 }, p) } end
end

function C.iroff(m)
  local key = (m.id or "jtac") .. "_ir"
  local s = B.spots[key]
  if s then s.spot:destroy(); B.spots[key] = nil end
end

-- ---- IR strobe -------------------------------------------------------------
-- A beam needs a source object AT the JTAC, so each strobe spawns its own blue infantry
-- unit there and flashes an IR spot from it. Arma refreshes the strobe at 1 Hz; if the
-- refreshes stop, the strobe is dropped (a stale strobe would mark a position nobody is at).

local function strobeTarget(s)
  local g = B.cfg.strobe_geom
  if g == "ground" then
    -- a bright dot on the ground. WARNING: looks like a pointer spot; brief the pilot (Vol 10 s7)
    local x, z = s.p.x + 15, s.p.z
    return { x = x, y = land.getHeight({ x = x, y = z }) + 0.2, z = z }
  end
  return { x = s.p.x, y = s.p.y + B.cfg.strobe_len_m, z = s.p.z }
end

local function strobeKill(id)
  local s = B.strobes[id]
  if not s then return end
  if s.spot then s.spot:destroy(); s.spot = nil end
  local g = s.group and Group.getByName(s.group)
  if g then g:destroy() end
  B.strobes[id] = nil
end

local function strobeSpawn(s)
  if s.spot then s.spot:destroy(); s.spot = nil end
  local old = s.group and Group.getByName(s.group)
  if old then old:destroy() end
  B.strobeN = B.strobeN + 1
  local name = "ABSTROBE_" .. B.strobeN
  coalition.addGroup(country.id.USA, Group.Category.GROUND, {
    name = name, task = "Ground Nothing", hidden = true,
    units = { { name = name .. "_1", type = "Soldier M4", x = s.p.x, y = s.p.z, heading = 0, skill = "Average" } },
  })
  s.group, s.unit = name, name .. "_1"
end

function C.strobe(m)
  local id = tostring(m.id or "jtac")
  local p = pt(m)
  local now = timer.getTime()
  local s = B.strobes[id]
  if not s then
    local n = 0
    for _ in pairs(B.strobes) do n = n + 1 end
    if n >= B.cfg.strobe_max then log("too many strobes, ignoring " .. id); return end
    s = { id = id, t0 = now, p = p }
    B.strobes[id] = s
    strobeSpawn(s)
  end
  s.mode = (m.mode == "steady") and "steady" or "flash"
  s.last = now
  local dx, dz = p.x - s.p.x, p.z - s.p.z
  if dx * dx + dz * dz > 10 * 10 then      -- the JTAC moved: new source unit at the new spot
    s.p = p
    strobeSpawn(s)
  end
end

function C.strobeoff(m)
  strobeKill(tostring(m.id or "jtac"))
end

function B.tickStrobe(_, t)
  local now = timer.getTime()
  for id, s in pairs(B.strobes) do
    if now - s.last > B.cfg.strobe_timeout then
      log("strobe " .. id .. " timed out")
      strobeKill(id)
    else
      local u = s.unit and Unit.getByName(s.unit)
      if u and u:isExist() then
        local want = (s.mode == "steady") or (((now - s.t0) % B.cfg.strobe_period) < B.cfg.strobe_on)
        if want and not s.spot then
          local ok, sp = pcall(Spot.createInfraRed, u, { x = 0, y = 1, z = 0 }, strobeTarget(s))
          if ok then s.spot = sp elseif not s.warned then s.warned = true; log("strobe spot failed: " .. tostring(sp)) end
        elseif not want and s.spot then
          s.spot:destroy(); s.spot = nil
        end
      end
    end
  end
  return t + B.cfg.strobe_tick
end

function C.smoke(m)
  trigger.action.smoke(pt(m), SMOKE[m.color or "green"] or 0)
end

function C.notice(m)
  trigger.action.outTextForCoalition(coalition.side.BLUE, "ARMA: " .. tostring(m.text), 15)
end

function C.hit(m)
  local p = pilot()
  if not p then return end
  local jp = p:getPoint()
  local power = math.max(1, (m.dmg or 0.3) * 40)        -- tune in testing (design 6.3)
  trigger.action.explosion({ x = jp.x + 15, y = jp.y, z = jp.z }, power)
end

local function respawn(m, p)
  local side = (m.side == "blue") and "blue" or "red"
  local typ = (UNIT_TYPES[side] or {})[m.kind] or UNIT_TYPES[side].inf_team or "Infantry AK"
  local name = "AB_" .. tostring(m.id)
  local country = (side == "blue") and country.id.USA or country.id.RUSSIA
  coalition.addGroup(country, Group.Category.GROUND, {
    name = name, task = "Ground Nothing",
    units = { { name = name .. "_1", type = typ, x = p.x, y = p.z, heading = math.rad(m.hdg or 0), skill = "Average" } },
  })
  B.units[m.id] = { x = p.x, z = p.z, name = name }
end

function C.unit(m)
  local p = pt(m)
  local u = B.units[m.id]
  if not u then return respawn(m, p) end
  local dx, dz = p.x - u.x, p.z - u.z
  if dx * dx + dz * dz > 100 * 100 then respawn(m, p) end   -- teleport; small moves ignored in v1
end

function C.unitgone(m)
  local u = B.units[m.id]
  if not u then return end
  local g = Group.getByName(u.name)
  if g then
    if m.dead then
      local un = g:getUnit(1)
      if un then trigger.action.explosion(un:getPoint(), 30) end
    else
      g:destroy()
    end
  end
  B.units[m.id] = nil
end

function C.static(m)
  local p = pt(m)
  local kinds = { bldg_small = "Shop", bldg_large = "Garage A", wall = "Block" }   -- placeholders, check in the editor
  coalition.addStaticObject(country.id.RUSSIA, {
    name = "ABS_" .. tostring(m.id), type = kinds[m.kind] or "Shop", x = p.x, y = p.z, heading = math.rad(m.hdg or 0),
  })
end

B.commands = C

-- what each command needs, so a broken message is refused with the field named (the DLL already
-- checks what it converts; this catches a mismatch between versions or a hand-made message)
-- (laser, IR and strobe without an id are the JTAC's own)
local NEEDS = {
  laser = { "lat", "lon" }, ir = { "lat", "lon" }, strobe = { "lat", "lon" }, smoke = { "lat", "lon" },
  unit = { "id", "lat", "lon" }, unitgone = { "id" }, static = { "id", "lat", "lon" },
}
local NUMERIC = { lat = true, lon = true, llat = true, llon = true, h = true, hdg = true, code = true, dmg = true }
function B.checkFields(m)
  for _, k in ipairs(NEEDS[m.t] or {}) do
    if m[k] == nil then return "no " .. k end
  end
  for k in pairs(NUMERIC) do
    local v = m[k]
    if v ~= nil and (type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge) then return k .. " is not a number" end
  end
  if m.id ~= nil and type(m.id) ~= "string" and type(m.id) ~= "number" then return "id is a " .. type(m.id) end
  return nil
end

function B.cmd(m)
  if type(m) ~= "table" or not m.t then return end
  local f = C[m.t]
  if not f then log("unknown command " .. tostring(m.t)); return end
  local bad = B.checkFields(m)
  if bad then
    B.badFields = (B.badFields or 0) + 1
    if B.badFields <= 20 or B.badFields % 100 == 0 then log("command " .. tostring(m.t) .. " refused: " .. bad .. " (" .. B.badFields .. " so far)") end
    return
  end
  local ok, err = pcall(f, m)
  if not ok then log("command " .. m.t .. " failed: " .. tostring(err)) end
end

-- ------------------------------------------------------------------ direct-mode receive

function B.tickIn(_, t)
  if not B.udp_in then return nil end
  for _ = 1, 50 do
    local data = B.udp_in:receive()
    if not data then break end
    local ok, m = pcall(B.decode, data)
    if ok and m then B.cmd(m) end
  end
  return t + 0.05
end

-- tiny JSON decoder for the flat messages Arma sends (direct mode only)
function B.decode(s)
  local pos = 1
  local function ws() pos = s:find("[^ \t\r\n]", pos) or #s + 1 end
  local val
  local function str()
    local out, i = {}, pos + 1
    while true do
      local c = s:sub(i, i)
      if c == "" then error("unterminated string") end
      if c == '"' then pos = i + 1; return table.concat(out) end
      if c == "\\" then
        local n = s:sub(i + 1, i + 1)
        local map = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" }
        if n == "u" then out[#out + 1] = string.char(tonumber(s:sub(i + 2, i + 5), 16) % 256); i = i + 6
        else out[#out + 1] = map[n] or n; i = i + 2 end
      else out[#out + 1] = c; i = i + 1 end
    end
  end
  function val()
    ws()
    local c = s:sub(pos, pos)
    if c == "{" then
      local o = {}; pos = pos + 1; ws()
      if s:sub(pos, pos) == "}" then pos = pos + 1; return o end
      while true do
        ws(); local k = str(); ws(); pos = pos + 1   -- ':'
        o[k] = val(); ws()
        local d = s:sub(pos, pos); pos = pos + 1
        if d == "}" then return o end
      end
    elseif c == "[" then
      local a = {}; pos = pos + 1; ws()
      if s:sub(pos, pos) == "]" then pos = pos + 1; return a end
      while true do
        a[#a + 1] = val(); ws()
        local d = s:sub(pos, pos); pos = pos + 1
        if d == "]" then return a end
      end
    elseif c == '"' then return str()
    elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
    elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
    elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
    else
      local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
      if not num or num == "" then error("bad json at " .. pos) end
      pos = pos + #num
      return tonumber(num)
    end
  end
  return val()
end

-- ------------------------------------------------------------------ start

function B.start()
  if B.started then return end
  B.started = true
  if require then
    local ok, socket = pcall(require, "socket")
    if ok and socket then
      B.udp = socket.udp()
      B.udp:settimeout(0)
      B.udp_in = socket.udp()
      B.udp_in:settimeout(0)
      local okb = B.udp_in:setsockname("*", B.cfg.port_in)
      if okb then
        B.mode = "direct"
        timer.scheduleFunction(guarded("in", B.tickIn), nil, timer.getTime() + 1)
      else
        B.udp_in = nil
        B.mode = "direct"
        log("could not bind " .. B.cfg.port_in .. "; send-only")
      end
    end
  end
  -- an error for one event is counted and logged with the event, never silent
  local rawOnEvent = H.onEvent
  local evErrors = 0
  function H:onEvent(e)
    local ok, err = pcall(rawOnEvent, self, e)
    if not ok then
      evErrors = evErrors + 1
      if evErrors == 1 or evErrors % 100 == 0 then log("event " .. tostring(e and e.id) .. " failed (" .. evErrors .. " so far): " .. tostring(err)) end
    end
  end
  world.addEventHandler(H)
  timer.scheduleFunction(guarded("weapons", B.tickWeapons), nil, timer.getTime() + 1)
  timer.scheduleFunction(guarded("strobe", B.tickStrobe), nil, timer.getTime() + 1)
  log("started, transport = " .. B.mode)
end

B.start()
