--[[ bridge_ms.lua  -  DCS mission side of the DCS-Arma bridge (Phase 1)

Load it from the mission: Triggers > MISSION START > DO SCRIPT FILE > bridge_ms.lua
(after ArmaBridge_OpsGraphics.lua if you use it).

What it does (design doc 6.3):
  * tracks the pilot's weapons (S_EVENT_SHOT) and sends wshot / wpos (10 Hz) / wimp
    (wimp carries the height and the direction of travel, so Arma can hit walls and windows)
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
  -- Server telemetry (23 Dec 2026, copying the rival setup: pilots install nothing). The mission
  -- script on the DCS server reads the aircraft itself, so the pilot needs no Export.lua.
  -- Use it ONLY without ArmaBridgeExport.lua on the pilot's PC (two sources = two "seats").
  -- Not available this way: the Apache's turret and TADS angles, its laser trigger, flare counts.
  server_telemetry = false, -- true: send the pilot's aircraft ("jet") from here, 20 a second
  telemetry_rate = 0.05,    -- s between those
  air_all = true,           -- every other blue player aircraft as "air" (TAK tracks, Arma log)
  air_rate = 0.25,          -- s between those (Arma draws them; TAK takes 1 a second)
  jtac_proxy = "JTAC_PROXY",
  weapon_rate = 0.1,        -- s between wpos updates
  weapon_fast = 0.02,       -- s between position checks in a weapon's last moments
  -- Arma fire hitting the aircraft (C.hit). DCS scripts can only hurt an aircraft with an explosion,
  -- so each Arma hit becomes a small one AT the spot it struck, sized by what hit it. TUNE both
  -- factors on the first night (first-night job 17 has the steps): a rifle burst should
  -- dent, a heavy MG should hurt, a MANPADS should usually bring a helicopter down.
  hit_bullet_k = 0.01,      -- DCS power per point of Arma 'hit' for bullets (7.62 mm ~ 0.12, 12.7 mm ~ 0.3)
  hit_exp_k = 0.02,         -- DCS power per point of Arma 'indirectHit' for explosive rounds and warheads
  hit_min = 0.02,           -- smallest and largest explosion sent
  hit_max = 20,
  mwarn_seconds = 6,        -- how long the missile-launch warning stays on screen
  -- mirrored Arma units (C.unit)
  unit_lead_s = 1.5,        -- steer toward where Arma says the unit will be this far ahead (= bridge_cfg unit_lead_s)
  unit_retask_s = 0.4,      -- shortest time between new routes for one unit
  unit_still_m = 1.0,       -- closer than this to its target: stand still
  unit_jump_inf = 40,       -- further than this from Arma's position: re-spawn in place (m)
  unit_jump_veh = 80,
  unit_max_inf = 6,         -- fastest it may be told to go, m/s
  unit_max_veh = 30,
  unit_immortal = true,     -- DCS weapons can't kill them: hits are decided in Arma
  unit_invisible = true,    -- DCS's own AI ignores them (no AI battles between mirrors)
  in_per_tick = 100,        -- most Arma messages handled per 0.05 s (mirrored units come 2 a second each)
  unit_max_dcs = 300,       -- most mirrored units DCS will hold, whatever Arma sends
  link_lost_s = 6,          -- no word from Arma this long: tell the pilot (Arma sends a heartbeat every 2 s)
  -- Buildings. The two games' maps don't have the same houses. Arma sends its buildings near the
  -- aircraft (C.static): one is placed in DCS only where DCS has no building of its own, so the
  -- pilot sees roughly the cover that exists in Arma. And DCS's own buildings near the aircraft are
  -- sent to Arma (bldg), which logs the ones Arma lacks. CHECK the types in the Mission Editor
  -- (Static objects, Fortifications); a wrong name spawns nothing and logs once.
  static_types = { bldg_small = "Shop", bldg_large = "Garage A", tower = "Comms tower M" },
  static_country = nil,     -- country for placed buildings; nil = a neutral one if DCS has it, else USA
  static_max = 400,         -- most buildings placed in DCS (each one costs DCS a little)
  bldg_scan_m = 1500,       -- radius around the aircraft for sending DCS's buildings to Arma
  bldg_every = 20,          -- s between those scans
  bldg_min_h = 3,           -- ignore DCS scenery lower than this (walls, poles)
  mwarn_sound = nil,        -- optional sound file packed in the .miz, played with the warning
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
    local ok, err = B.udp:sendto(s, B.cfg.host, B.cfg.port_out)
    if not ok then
      B.sendFails = (B.sendFails or 0) + 1
      if B.sendFails == 1 or B.sendFails % 1000 == 0 then log("send to Arma failed (" .. tostring(err) .. "), " .. B.sendFails .. " so far: B.cfg.host wrong, network or VPN down") end
    end
  else
    B.queue[#B.queue + 1] = s
    if #B.queue > 2000 then
      table.remove(B.queue, 1)
      if not B.queueWarned then
        B.queueWarned = true
        log("hook transport, but nothing is collecting messages: install Scripts\\Hooks\\ArmaBridge.lua (or make LuaSocket available to the mission)")
        trigger.action.outTextForCoalition(coalition.side.BLUE, "Arma bridge: messages are piling up - the hook relay (Scripts\\Hooks\\ArmaBridge.lua) isn't running", 20)
      end
    end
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
      if u and u:isExist() then
        local c = u:getDesc().category
        if c == Unit.Category.AIRPLANE or c == Unit.Category.HELICOPTER then found = u; break end
      end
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

-- DCS may leave weapon_name empty: name the gun after the airframe
local function gunName(e)
  if e.weapon_name and e.weapon_name ~= "" then return e.weapon_name end
  return e.initiator:getDesc().category == Unit.Category.HELICOPTER and "M230" or "GAU8"
end

-- ------------------------------------------------------------------ weapons

local function vadd(a, b, k) return { x = a.x + b.x * k, y = a.y + b.y * k, z = a.z + b.z * k } end
local function vlen(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end

-- ---- events ------------------------------------------------------------------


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
    B.weapons[id] = { obj = w, type = typ, p = p, v = w:getVelocity(), t = timer.getTime() }
    B.emit({ t = "wshot", id = id, type = typ, cat = wcat(w), lat = lat, lon = lon, agl = agl(p) })
    if B.cfg.debug then log("shot " .. typ) end
  elseif e.id == world.event.S_EVENT_SHOOTING_START and isPilot(e.initiator) then
    B.emit({ t = "gun", on = true, type = gunName(e) })
  elseif e.id == world.event.S_EVENT_SHOOTING_END and isPilot(e.initiator) then
    B.emit({ t = "gun", on = false, type = gunName(e) })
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

-- Positions go to Arma at weapon_rate. Close to the ground the weapon is checked every
-- weapon_fast instead: a rocket covers 50 m in 0.1 s, so the last 10 Hz point could be 50 m short.
function B.tickWeapons(_, t)
  local now, low = timer.getTime(), false
  B.lagMax = math.max(B.lagMax or 0, now - t)   -- how late DCS ran this: about its frame time when busy
  for id, wt in pairs(B.weapons) do
    local w = wt.obj
    if w and w:isExist() then
      wt.p, wt.v, wt.t = w:getPoint(), w:getVelocity(), now
      local h = agl(wt.p)
      if h < vlen(wt.v) * 0.35 then low = true end
      if now - (wt.sent or -1) >= B.cfg.weapon_rate - 0.005 then
        wt.sent = now
        local lat, lon = ll(wt.p)
        B.emit({ t = "wpos", id = id, lat = lat, lon = lon, agl = h, vel = { wt.v.x, wt.v.z, wt.v.y } })
      end
    else
      -- gone since the last check: carry it on to the ground if it could have got there in that time.
      -- If not, it hit something above the ground; Arma follows the same line onward from this point.
      local p, v = wt.p, wt.v
      local h = agl(p)
      if v.y < 0 and h > 0 and h / -v.y <= (now - wt.t) * 1.5 + 0.02 then
        p = vadd(p, v, h / -v.y)
        h = 0
      end
      local lat, lon = ll(p)
      B.emit({ t = "wimp", id = id, type = wt.type, lat = lat, lon = lon, agl = math.max(h, 0), vel = { v.x, v.z, v.y } })
      B.weapons[id] = nil
    end
  end
  return t + (low and B.cfg.weapon_fast or B.cfg.weapon_rate)
end

-- ------------------------------------------------------------------ commands from Arma

local SMOKE = { green = 0, red = 1, white = 2, orange = 3, blue = 4 }

-- DCS look-alikes for Arma units. CHECK the names in the Mission Editor's ground unit list; a wrong
-- one spawns nothing and is logged once, then that kind falls back to the side's rifleman.
local UNIT_TYPES = {
  red  = { inf_team = "Infantry AK", inf_rifle = "Infantry AK", inf_mg = "Infantry AK", inf_at = "Paratrooper RPG-16",
           car = "UAZ-469", apc = "BTR-80", ifv = "BMP-2", tank = "T-72B", truck = "Ural-375",
           aaa = "ZSU-23-4 Shilka", shorad = "Strela-10M3", sam = "Osa 9A33 ln", sam_manpads = "SA-18 Igla manpad" },
  blue = { inf_team = "Soldier M4", inf_rifle = "Soldier M4", inf_mg = "Soldier M249", inf_at = "Soldier M4",
           car = "Hummer", apc = "M-113", ifv = "M-2 Bradley", tank = "M-1 Abrams", truck = "M 818" },
}
B.UNIT_TYPES = UNIT_TYPES
local VEHICLE_KINDS = { car = true, apc = true, ifv = true, tank = true, truck = true, aaa = true, shorad = true, sam = true }

local function pt(m)
  local p = coord.LLtoLO(m.lat, m.lon, 0)
  p.y = land.getHeight({ x = p.x, y = p.z })
  return p
end

-- Laser and IR spots also carry `h`, the spot's height above the ground in Arma: a spot on a
-- second-floor window must be up there in DCS too, or the missile flies to the foot of the wall.
local function spotPt(m)
  local p = pt(m)
  p.y = p.y + math.max(0, math.min(tonumber(m.h) or 0, 300))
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
  local p = spotPt(m)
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
  local p = spotPt(m)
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

-- An Arma round or warhead hit the stand-in aircraft. `off` = where on the airframe, metres
-- {forward, right, up} from its centre; `kind` bullet/shell/rocket/missile; Arma's `hit`,
-- `ind` (indirectHit) and `exp` (explosive share) say how hard. An old message without `off`
-- gets the old treatment: one explosion 15 m away, sized by Arma's damage.
function B.hitPower(m)
  local c = B.cfg
  local explosive = (tonumber(m.exp) or 0) > 0.5 or m.kind == "missile" or m.kind == "rocket" or m.kind == "shell"
  local power
  if explosive and (tonumber(m.ind) or 0) > 0 then
    power = c.hit_exp_k * tonumber(m.ind)
  else
    power = c.hit_bullet_k * (tonumber(m.hit) or 0)
  end
  return math.max(c.hit_min, math.min(c.hit_max, power))
end
function C.hit(m)
  local p = pilot()
  if not p then return end
  if type(m.off) ~= "table" then
    local jp = p:getPoint()
    local power = math.max(1, (m.dmg or 0.3) * 40)
    trigger.action.explosion({ x = jp.x + 15, y = jp.y, z = jp.z }, power)
    return
  end
  local pos = p:getPosition()   -- p = centre, x = forward, y = up, z = right
  local f, r, u = tonumber(m.off[1]) or 0, tonumber(m.off[2]) or 0, tonumber(m.off[3]) or 0
  local at = {
    x = pos.p.x + pos.x.x * f + pos.z.x * r + pos.y.x * u,
    y = pos.p.y + pos.x.y * f + pos.z.y * r + pos.y.y * u,
    z = pos.p.z + pos.x.z * f + pos.z.z * r + pos.y.z * u,
  }
  local power = B.hitPower(m)
  trigger.action.explosion(at, power)
  if B.cfg.debug then log(string.format("hit %s %s at %.1f/%.1f/%.1f power %.3f", tostring(m.kind), tostring(m.ammo), f, r, u, power)) end
end

-- Arma fired a missile at the stand-in aircraft: tell the crew, the way a missile warner would.
function C.mwarn(m)
  local clock = math.floor((tonumber(m.clock) or 12) + 0.5)
  if clock < 1 or clock > 12 then clock = 12 end
  trigger.action.outTextForCoalition(coalition.side.BLUE, string.format("MISSILE LAUNCH, %d O'CLOCK", clock), B.cfg.mwarn_seconds)
  if B.cfg.mwarn_sound then trigger.action.outSoundForCoalition(coalition.side.BLUE, B.cfg.mwarn_sound) end
end

-- Mirrored Arma units (design R4). Each Arma soldier or vehicle near the aircraft is one DCS unit,
-- so the pod sees what is really there. DCS ground units can't be moved by script except by
-- re-spawning (a visible jump), so each one is steered instead: a route from where it is to where
-- Arma says it will be in about 1.5 s (`llat`/`llon`), at the speed that gets it there. DCS then
-- walks or drives it, smoothly. Only a unit that is far off (blocked by a DCS house, say) is
-- re-spawned in place. They hold fire, DCS's AI ignores them and DCS weapons can't kill them:
-- Arma decides who lives (unitgone).
B.unitBad = B.unitBad or {}
local function setupUnit(name)
  local g = Group.getByName(name)
  local c = g and g.getController and g:getController()
  if not c then return end
  pcall(function()
    c:setOption(AI.Option.Ground.id.ROE, AI.Option.Ground.val.ROE.WEAPON_HOLD)
    c:setOption(AI.Option.Ground.id.ALARM_STATE, AI.Option.Ground.val.ALARM_STATE.GREEN)
  end)
  if B.cfg.unit_immortal then pcall(function() c:setCommand({ id = "SetImmortal", params = { value = true } }) end) end
  if B.cfg.unit_invisible then pcall(function() c:setCommand({ id = "SetInvisible", params = { value = true } }) end) end
end
local function respawn(m, p)
  if not B.units[m.id] then
    local n = 0
    for _ in pairs(B.units) do n = n + 1 end
    if n >= B.cfg.unit_max_dcs then
      if not B.unitCapLogged then B.unitCapLogged = true; log("mirrored units at unit_max_dcs (" .. n .. "); more are ignored") end
      return
    end
  end
  local side = (m.side == "blue") and "blue" or "red"
  local types = UNIT_TYPES[side]
  local typ = types[m.kind] or types.inf_team
  if B.unitBad[typ] then typ = types.inf_team end
  local name = "AB_" .. tostring(m.id)
  local cid = (side == "blue") and country.id.USA or country.id.RUSSIA
  local ok, err = pcall(coalition.addGroup, cid, Group.Category.GROUND, {
    name = name, task = "Ground Nothing",
    units = { { name = name .. "_1", type = typ, x = p.x, y = p.z, heading = math.rad(m.hdg or 0), skill = "Average" } },
  })
  if not ok then
    if not B.unitBad[typ] then log("unit type '" .. typ .. "' failed (" .. tostring(err) .. "): check UNIT_TYPES") end
    B.unitBad[typ] = true
    return
  end
  setupUnit(name)
  B.units[m.id] = { x = p.x, z = p.z, name = name, veh = VEHICLE_KINDS[m.kind] or false, tasked = -1, moving = false }
end
B.respawnUnit = respawn

-- the route DCS's ground AI follows: from here to there at `spd` m/s, off road
function B.unitRoute(from, to, spd)
  local function wp(p) return { x = p.x, y = p.z, action = "Off Road", speed = spd, type = "Turning Point", speed_locked = true, ETA_locked = false } end
  return { id = "Mission", params = { route = { points = { wp(from), wp(to) } } } }
end

function C.unit(m)
  local c = B.cfg
  local p = pt(m)
  local u = B.units[m.id]
  if not u then return respawn(m, p) end
  local g = Group.getByName(u.name)
  local un = g and g.getUnit and g:getUnit(1)
  if not (un and un:isExist()) then return respawn(m, p) end
  local cur = un:getPoint()
  local far = u.veh and c.unit_jump_veh or c.unit_jump_inf
  local ex, ez = p.x - cur.x, p.z - cur.z
  if ex * ex + ez * ez > far * far then return respawn(m, p) end
  local to = (m.llat and m.llon) and pt({ lat = m.llat, lon = m.llon }) or p
  local dx, dz = to.x - cur.x, to.z - cur.z
  local d = math.sqrt(dx * dx + dz * dz)
  local now = timer.getTime()
  if d < c.unit_still_m then
    if u.moving then                               -- arrived and Arma's unit is standing: stop here
      g:getController():setTask(B.unitRoute(cur, cur, 0))
      u.moving = false
    end
    return
  end
  if now - u.tasked < c.unit_retask_s then return end
  local spd = math.max(0.5, math.min(u.veh and c.unit_max_veh or c.unit_max_inf, d / c.unit_lead_s))
  g:getController():setTask(B.unitRoute(cur, to, spd))
  u.tasked, u.moving = now, true
end

function C.unitgone(m)
  local u = B.units[m.id]
  if not u then return end
  local g = Group.getByName(u.name)
  if g then
    local un = g.getUnit and g:getUnit(1)
    if m.dead and u.veh and un and un:isExist() then
      -- a destroyed Arma vehicle: a burning wreck's smoke where it was (DCS can't leave the wreck itself)
      pcall(trigger.action.effectSmokeBig, un:getPoint(), 1, 0.5)
    end
    g:destroy()
  end
  B.units[m.id] = nil
end

-- An Arma building near the aircraft. Placed only if DCS has none of its own there.
B.statics = B.statics or { n = 0, done = {}, bad = {} }
function B.dcsHasBuilding(p, r)
  local found = false
  if not (world.searchObjects and Object and Object.Category and world.VolumeType) then return false end
  world.searchObjects(Object.Category.SCENERY, { id = world.VolumeType.SPHERE, params = { point = p, radius = r } }, function()
    found = true
    return false
  end)
  return found
end
function C.static(m)
  local S = B.statics
  if S.done[m.id] or S.n >= B.cfg.static_max then return end
  S.done[m.id] = true
  local p = pt(m)
  local r = math.max(tonumber(m.len) or 10, tonumber(m.wid) or 10) / 2 + 3
  if B.dcsHasBuilding(p, r) then return end
  local typ = B.cfg.static_types[m.kind] or B.cfg.static_types.bldg_small
  if S.bad[typ] then return end
  local cid = B.cfg.static_country or (country.id.UN_PEACEKEEPERS) or country.id.USA
  local ok, err = pcall(coalition.addStaticObject, cid, {
    name = "ABS_" .. tostring(m.id), type = typ, category = "Fortifications",
    x = p.x, y = p.z, heading = math.rad(m.hdg or 0),
  })
  if ok then
    S.n = S.n + 1
  else
    S.bad[typ] = true
    log("static type '" .. typ .. "' failed (" .. tostring(err) .. "): check static_types")
  end
end

-- DCS's own buildings near the aircraft, to Arma, 20 at a time (one datagram)
B.bldgSent = B.bldgSent or {}
function B.tickBldg(_, t)
  local p = pilot()
  if p and world.searchObjects then
    local c = p:getPoint()
    local batch = {}
    local function flush()
      if #batch > 0 then B.emit({ t = "bldg", pts = batch }); batch = {} end
    end
    world.searchObjects(Object.Category.SCENERY, { id = world.VolumeType.SPHERE, params = { point = c, radius = B.cfg.bldg_scan_m } }, function(o)
      local ok, key = pcall(function() return o:getName() end)
      key = ok and key or tostring(o)
      if not B.bldgSent[key] then
        B.bldgSent[key] = true
        local d = o.getDesc and o:getDesc() or {}
        local h = (d.box and d.box.max and d.box.min) and (d.box.max.y - d.box.min.y) or 0
        if h >= B.cfg.bldg_min_h then
          local q = o:getPoint()
          local lat, lon = ll(q)
          batch[#batch + 1] = { lat, lon, math.floor(h + 0.5) }
          if #batch >= 20 then flush() end
        end
      end
      return true
    end)
    flush()
  end
  return t + B.cfg.bldg_every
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
  local now = timer.getTime()
  if B.linkLost then
    B.linkLost = false
    trigger.action.outTextForCoalition(coalition.side.BLUE, string.format("ARMA LINK BACK after %d s", math.floor(now - (B.lastArma or now))), 8)
    log("link back")
  elseif not B.lastArma then
    trigger.action.outTextForCoalition(coalition.side.BLUE, "ARMA LINK UP", 5)
  end
  B.lastArma = now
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
  for _ = 1, B.cfg.in_per_tick do
    local data = B.udp_in:receive()
    if not data then break end
    local ok, m = pcall(B.decode, data)
    if ok and m then
      B.cmd(m)
    else
      B.badIn = (B.badIn or 0) + 1
      if B.badIn == 1 or B.badIn % 100 == 0 then log("message from Arma not understood (" .. B.badIn .. " so far): " .. tostring(m) .. " | " .. tostring(data):sub(1, 120)) end
    end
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
  timer.scheduleFunction(guarded("mission", B.tickMission), nil, timer.getTime() + 1)
  timer.scheduleFunction(guarded("bldg", B.tickBldg), nil, timer.getTime() + 5)
  timer.scheduleFunction(guarded("link", B.tickLink), nil, timer.getTime() + 2)
  timer.scheduleFunction(guarded("telemetry", B.tickTelemetry), nil, timer.getTime() + 1)
  timer.scheduleFunction(guarded("air", B.tickAir), nil, timer.getTime() + 2)
  log("started, transport = " .. B.mode)
  -- on screen, so a missing piece shows at once instead of failing silently
  local how = B.mode == "direct" and string.format("sending to %s:%d, listening on %d", B.cfg.host, B.cfg.port_out, B.cfg.port_in)
    or "hook transport: needs Scripts\\Hooks\\ArmaBridge.lua installed"
  trigger.action.outTextForCoalition(coalition.side.BLUE, "Arma bridge mission script running (" .. how .. "). Waiting for Arma...", 15)
end

-- ------------------------------------------------------------------ server telemetry

-- heading (true), pitch and bank in radians from a unit's position matrix (x forward, y up, z right;
-- DCS world x north, y up, z east). Bank is positive with the right wing down. VERIFY that this is
-- Export.lua's LoGetSelfData sign (Phase 0: fly a right bank with both running and compare the log).
local function attitude(pos)
  local f, u, r = pos.x, pos.y, pos.z
  local hdg = math.atan2(f.z, f.x)
  if hdg < 0 then hdg = hdg + 2 * math.pi end
  local pitch = math.asin(math.max(-1, math.min(1, f.y)))
  local bank = math.atan2(-r.y, u.y)
  return hdg, pitch, bank
end
B.attitude = attitude

local function airInfo(u)
  local p = u:getPoint()
  local lat, lon, alt = ll(p)
  local hdg, pitch, bank = attitude(u:getPosition())
  local v = u:getVelocity() or { x = 0, y = 0, z = 0 }
  return p, lat, lon, alt, hdg, pitch, bank, v
end

-- the pilot's aircraft, as Export.lua would send it
function B.tickTelemetry(_, t)
  if not B.cfg.server_telemetry then return t + 1 end
  local u = pilot()
  if u and u:isExist() then
    local p, lat, lon, alt, hdg, pitch, bank, v = airInfo(u)
    local af = u:getTypeName()
    local who = (u.getPlayerName and u:getPlayerName()) or u:getName()
    local now = timer.getTime()
    if af ~= B.telAf or who ~= B.telWho or now - (B.telHello or -100) > 10 then
      -- hello as Export.lua sends it, so Arma picks the stand-in and callsign
      B.telAf, B.telWho, B.telHello = af, who, now
      B.emit({ t = "hello", ver = "server", pilot = tostring(who or ""), airframe = tostring(af), map = tostring(env and env.mission and env.mission.theatre or ""), dver = "", cal = "none" })
    end
    -- gear: draw argument 0 is the nose gear on most DCS aircraft (1 = down). VERIFY per airframe
    local okg, gear = pcall(function() return u:getDrawArgumentValue(0) end)
    B.emit({ t = "jet", lat = lat, lon = lon, agl = agl(p), alt = alt, hdg = hdg, pitch = pitch, bank = bank,
             vel = { v.x, v.z, v.y }, gear = (okg and type(gear) == "number") and gear or 1, flaps = 0, ab = 0 })
  end
  return t + B.cfg.telemetry_rate
end

-- every other blue player aircraft on the server (several jets at once, as the rival setup has)
function B.tickAir(_, t)
  if not B.cfg.air_all then return t + 5 end
  local lead = pilot()
  local leadName = lead and lead:isExist() and lead:getName() or nil
  for _, u in ipairs(coalition.getPlayers(coalition.side.BLUE) or {}) do
    if u and u:isExist() and u:getName() ~= leadName then
      local c = u:getDesc().category
      if c == Unit.Category.AIRPLANE or c == Unit.Category.HELICOPTER then
        local _, lat, lon, alt, hdg, _, _, v = airInfo(u)
        B.emit({ t = "air", uid = tonumber(u:getID()) or 0, cs = tostring((u.getPlayerName and u:getPlayerName()) or u:getName()),
                 af = u:getTypeName(), lat = lat, lon = lon, alt = alt, hdg = hdg, vel = { v.x, v.z, v.y } })
      end
    end
  end
  return t + B.cfg.air_rate
end

-- Which DCS map is loaded (only the mission environment knows), every 30 s so Arma hears it
-- whenever it starts. Arma warns if it isn't the map the bridge is calibrated for.
function B.tickMission(_, t)
  local map = env and env.mission and env.mission.theatre or "?"
  -- `up` goes back to ~0 when the mission restarts (Arma resends its units and buildings);
  -- `lag` lets Arma send fewer mirrored units when DCS is struggling
  B.emit({ t = "mission", map = tostring(map), up = timer.getTime(), lag = B.lagMax or 0 })
  B.lagMax = 0
  return t + 5
end

-- Arma's heartbeat (every 2 s) or any other message keeps this quiet; silence = link lost
function C.hb(m) end
function B.tickLink(_, t)
  local now = timer.getTime()
  if B.lastArma then
    local gap = now - B.lastArma
    if gap > B.cfg.link_lost_s and not B.linkLost then
      B.linkLost = true
      trigger.action.outTextForCoalition(coalition.side.BLUE, "ARMA LINK LOST: nothing from Arma for " .. math.floor(gap) .. " s", 10)
      log("link lost")
    end
  end
  return t + 2
end

B.start()
