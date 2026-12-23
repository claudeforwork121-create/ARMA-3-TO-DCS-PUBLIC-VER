--[[ Hooks/ArmaBridgeTerrainDump.lua  -  matching-map tool (docs/design/matching-map.md)

A one-off developer tool, not part of a normal sortie. It samples DCS's own terrain over the
bridge box so the Arma terrain can be built to match it, the way the rival setup's maps match
DCS "within a foot".

Install:
  Saved Games\DCS\Scripts\Hooks\ArmaBridgeTerrainDump.lua   (this file)
  Saved Games\DCS\Scripts\ArmaBridge\terrain_dump_ms.lua     (from dcs/terrain_dump_ms.lua)
Ask for a dump by writing  Saved Games\DCS\ArmaBridge\terrain_request.lua :
  return { lat = 41.985, lon = 44.115, size = 16384, step = 4, scenery = true }
Then start any mission on that map (single player is fine) and leave it running. Progress
goes to dcs.log ("ArmaBridgeTerrain"). When it finishes, the request file is renamed to
terrain_request.done.lua and the results are in Saved Games\DCS\ArmaBridge\terrain\ :
  heights.asc      ESRI ASCII grid, metres, north row first (Terrain Builder / QGIS)
  surface.asc      same grid: 1 land, 2 shallow water, 3 water, 4 road, 5 runway
  control.csv      landmarks for tools/calibrate.py (fit the transform, check the error)
  scenery.csv      DCS buildings, walls and bridges: where to put matching Arma objects
  meta.json        box, step, corner positions, DCS map

It works a few rows per frame inside a time budget, so the sim stays responsive.
UNTESTED in DCS: tested against a fake DCS API only.
]]

local STATE = "mission"           -- same as Hooks/ArmaBridge.lua; Phase 0 Test 1 decides
local BUDGET_S = 0.020            -- seconds of work per frame

local TD = { job = nil }

local function base() return lfs.writedir() .. "ArmaBridge/" end
local function logi(s) log.write("ArmaBridgeTerrain", log.INFO, s) end
local function loge(s) log.write("ArmaBridgeTerrain", log.ERROR, s) end

-- run code in the mission scripting state; returns the result string or nil, err
local function inMission(code)
  local res, ok = net.dostring_in(STATE, code)
  if ok == false then return nil, res end
  return res
end

local function readFile(p)
  local f = io.open(p, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function start()
  local reqPath = base() .. "terrain_request.lua"
  local src = readFile(reqPath)
  if not src then return end
  local fn, err = loadstring(src)
  if not fn then loge("bad request file: " .. tostring(err)) return end
  local ok, req = pcall(fn)
  if not ok or type(req) ~= "table" then loge("request file must return a table") return end
  local lib = readFile(lfs.writedir() .. "Scripts/ArmaBridge/terrain_dump_ms.lua")
  if not lib then loge("missing Scripts/ArmaBridge/terrain_dump_ms.lua") return end
  local _, e1 = inMission(lib)
  if e1 then loge("injecting the mission side failed: " .. tostring(e1)) return end
  local meta, e2 = inMission(string.format("return ArmaTerrain.setup(%.7f, %.7f, %.3f, %.3f)",
    tonumber(req.lat) or 0, tonumber(req.lon) or 0, tonumber(req.size) or 16000, tonumber(req.step) or 4))
  if not meta or meta == "" then loge("setup failed: " .. tostring(e2)) return end
  local n = tonumber(meta:match('"n":(%d+)'))
  local step = tonumber(meta:match('"step":([%d%.]+)'))
  local dir = base() .. "terrain/"
  lfs.mkdir(base())
  lfs.mkdir(dir)
  local h = io.open(dir .. "heights.asc", "wb")
  local s = io.open(dir .. "surface.asc", "wb")
  if not (h and s) then loge("can't write in " .. dir) return end
  for _, f in ipairs({ h, s }) do
    -- point samples: the first sample sits at (0, 0), the box's south-west corner
    f:write(string.format("ncols %d\nnrows %d\nxllcenter 0\nyllcenter 0\ncellsize %s\nNODATA_value -9999\n", n, n, tostring(step)))
  end
  TD.job = { req = req, reqPath = reqPath, dir = dir, n = n, row = n - 1, h = h, s = s, meta = meta,
             tile = 1000, ti = 0, tj = 0, tiles = math.ceil((n - 1) * step / 1000), scen = nil, t0 = os.time() }
  logi(string.format("dump started: %d x %d samples every %s m, box %s m", n, n, tostring(step), tostring((n - 1) * step)))
end

local function finish()
  local j = TD.job
  local f = io.open(j.dir .. "meta.json", "wb")
  if f then f:write(j.meta) f:close() end
  local cp = inMission("return ArmaTerrain.control(9)")
  f = io.open(j.dir .. "control.csv", "wb")
  if f then
    f:write("# from ArmaBridgeTerrainDump: DCS lat/lon at Arma x/y of a terrain built from heights.asc\n")
    f:write("name,lat,lon,arma_x,arma_y,dcs_ground_m,arma_ground_m,use\n")
    f:write(cp or "")
    f:write("\n")
    f:close()
  end
  os.rename(j.reqPath, base() .. "terrain_request.done.lua")
  logi(string.format("dump finished in %d s: %s", os.time() - j.t0, j.dir))
  TD.job = nil
end

local function work()
  local j = TD.job
  if not j then return end
  local t0 = os.clock()
  -- 1. heights, north row first (ESRI order)
  while j.row >= 0 and os.clock() - t0 < BUDGET_S do
    local res = inMission(string.format("local a, b = ArmaTerrain.row(%d); return a .. '|' .. b", j.row))
    if not res or not res:find("|", 1, true) then
      loge("row " .. j.row .. " failed; stopping") j.h:close() j.s:close() TD.job = nil return
    end
    local a, b = res:match("^(.-)|(.*)$")
    j.h:write(a, "\n")
    j.s:write(b, "\n")
    j.row = j.row - 1
    if j.row % 256 == 0 then logi(string.format("heights: %d rows left", j.row + 1)) end
  end
  if j.row >= 0 then return end
  if j.h then j.h:close() j.s:close() j.h, j.s = nil, nil end
  -- 2. scenery, one 1 km tile per call
  if j.req.scenery then
    if not j.scen then
      j.scen = io.open(j.dir .. "scenery.csv", "wb")
      j.scen:write("arma_x,arma_y,ground_h,type,heading_deg,len,wid,hgt\n")
    end
    while j.ti < j.tiles and os.clock() - t0 < BUDGET_S do
      local res = inMission(string.format("return ArmaTerrain.scenery(%d, %d, %d)", j.ti, j.tj, j.tile))
      if res and res ~= "" then j.scen:write(res, "\n") end
      j.tj = j.tj + 1
      if j.tj >= j.tiles then j.tj = 0 j.ti = j.ti + 1 end
    end
    if j.ti < j.tiles then return end
    j.scen:close()
  end
  finish()
end

function TD.onSimulationStart()
  local ok, err = pcall(start)
  if not ok then loge("start failed: " .. tostring(err)) end
end

function TD.onSimulationFrame()
  if not TD.job then return end
  local ok, err = pcall(work)
  if not ok then loge("stopped: " .. tostring(err)) TD.job = nil end
end

function TD.onSimulationStop()
  local j = TD.job
  if j then
    for _, f in ipairs({ j.h, j.s, j.scen }) do pcall(function() f:close() end) end
    logi("mission stopped before the dump finished; it starts again next mission")
  end
  TD.job = nil
end

DCS.setUserCallbacks(TD)
