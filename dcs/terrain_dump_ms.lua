--[[ terrain_dump_ms.lua  -  matching-map tool, mission side (docs/design/matching-map.md)

Runs inside the DCS mission scripting environment. The hook script
Hooks/ArmaBridgeTerrainDump.lua injects it and calls it a row at a time, so DCS never
stalls for long. Nothing here writes files: it only returns text to the hook.

The Arma terrain is built in DCS's OWN flat coordinates:
  Arma x = DCS z (east)  - z0      Arma y = DCS x (north) - x0
with (x0, z0) the south-west corner of the box. Heights come straight from land.getHeight.
So the shape of every hill is DCS's, not a real-world elevation model that DCS may not match.
]]

ArmaTerrain = ArmaTerrain or {}
local T = ArmaTerrain

-- surface codes as land.getSurfaceType returns them (1 land, 2 shallow water, 3 water, 4 road, 5 runway)
local SURF = land and land.SurfaceType or { LAND = 1, SHALLOW_WATER = 2, WATER = 3, ROAD = 4, RUNWAY = 5 }

--- lat, lon: box centre; size: metres per side; step: metres between samples
function T.setup(lat, lon, size, step)
  assert(type(lat) == "number" and type(lon) == "number", "lat/lon")
  assert(size and size >= 100 and size <= 100000, "size 100..100000 m")
  assert(step and step >= 1 and step <= size / 4, "step 1 m .. size/4")
  local c = coord.LLtoLO(lat, lon, 0)
  T.size, T.step = size, step
  T.n = math.floor(size / step + 0.5) + 1          -- samples per side (corner to corner)
  T.x0 = c.x - (T.n - 1) * step / 2                -- south edge (DCS x is north)
  T.z0 = c.z - (T.n - 1) * step / 2                -- west edge (DCS z is east)
  T.lat, T.lon = lat, lon
  local sw_lat, sw_lon = coord.LOtoLL({ x = T.x0, y = 0, z = T.z0 })
  return string.format('{"n":%d,"step":%.3f,"size":%.3f,"x0":%.3f,"z0":%.3f,"lat":%.7f,"lon":%.7f,"sw_lat":%.7f,"sw_lon":%.7f,"theatre":"%s"}',
    T.n, step, (T.n - 1) * step, T.x0, T.z0, lat, lon, sw_lat, sw_lon,
    tostring(env and env.mission and env.mission.theatre or ""))
end

--- One row of heights, west to east. r = 0 is the SOUTH edge. Returns "h h h ..." (2 decimals)
--- and the matching surface codes "1 1 4 3 ...".
function T.row(r)
  local x = T.x0 + r * T.step
  local hs, ss = {}, {}
  for c = 0, T.n - 1 do
    local p = { x = x, y = T.z0 + c * T.step }      -- Vec2: y is DCS z
    hs[#hs + 1] = string.format("%.2f", land.getHeight(p))
    ss[#ss + 1] = tostring(land.getSurfaceType and land.getSurfaceType(p) or SURF.LAND)
  end
  return table.concat(hs, " "), table.concat(ss, " ")
end

--- k x k control points spread over the box, in calibrate.py's landmarks format:
--- name,lat,lon,arma_x,arma_y,dcs_ground_m,arma_ground_m,use   (arma_ground_m left empty: fill it from the built terrain)
function T.control(k)
  k = k or 9
  local lines = {}
  for i = 0, k - 1 do
    for j = 0, k - 1 do
      local ax = (T.n - 1) * T.step * j / (k - 1)
      local ay = (T.n - 1) * T.step * i / (k - 1)
      local p = { x = T.x0 + ay, y = 0, z = T.z0 + ax }
      local lat, lon = coord.LOtoLL(p)
      local h = land.getHeight({ x = p.x, y = p.z })
      lines[#lines + 1] = string.format("cp_%d_%d,%.7f,%.7f,%.2f,%.2f,%.2f,,y", i, j, lat, lon, ax, ay, h)
    end
  end
  return table.concat(lines, "\n")
end

--- DCS's own scenery objects (buildings, walls, bridges...) in one tile of the box.
--- Tiles are tile x tile metres; (ti, tj) from the south-west. Returns CSV lines:
--- arma_x,arma_y,ground_h,type,heading_deg,len,wid,hgt
function T.scenery(ti, tj, tile)
  tile = tile or 1000
  if not (world and world.searchObjects and Object and Object.Category) then return "" end
  local mnx, mnz = T.x0 + ti * tile, T.z0 + tj * tile
  local vol = { id = world.VolumeType.BOX, params = { min = { x = mnx, y = -1000, z = mnz }, max = { x = mnx + tile, y = 10000, z = mnz + tile } } }
  local out = {}
  world.searchObjects(Object.Category.SCENERY, vol, function(o)
    local ok, line = pcall(function()
      local p = o:getPoint()
      local pos = o:getPosition()
      local hdg = pos and math.deg(math.atan2(pos.x.z, pos.x.x)) % 360 or 0
      local d = o:getDesc() or {}
      local b = d.box
      local len, wid, hgt = 0, 0, 0
      if b and b.max and b.min then
        len, wid, hgt = b.max.x - b.min.x, b.max.z - b.min.z, b.max.y - b.min.y
      end
      local tn = tostring(o:getTypeName() or ""):gsub("[,\n\r]", " ")
      return string.format("%.2f,%.2f,%.2f,%s,%.1f,%.1f,%.1f,%.1f", p.z - T.z0, p.x - T.x0, land.getHeight({ x = p.x, y = p.z }), tn, hdg, len, wid, hgt)
    end)
    if ok and line then out[#out + 1] = line end
    return true
  end)
  return table.concat(out, "\n")
end

return T
