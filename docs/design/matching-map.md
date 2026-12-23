# Matching map: an Arma terrain built from DCS's own ground

Version 0.1, 23 Dec 2026. Status: tools written and tested against a fake DCS; nothing has run in DCS or Terrain Builder.

**Why:** the rival setup claims positions match "within a foot". The reason is that they build their own Arma terrain to match DCS, not an existing one (their Showcase #2 video, Dec 2026). We calibrate PMC Georgia (Tskhinvali) against DCS Caucasus, so we should expect errors of metres. Lasers, IR and smoke hide most of that for CAS. It still shows when a DCS helicopter lands on Arma ground, or when the pilot's pod sees a wall the Arma players don't have.

**The idea:** build the Arma terrain in **DCS's own flat coordinates**, from **DCS's own heights**:
- Arma x = DCS z (east) − z0, and Arma y = DCS x (north) − x0, with (x0, z0) the box's south-west corner;
- every hill is then DCS's shape, not a real-world model that DCS may differ from;
- the coordinate transform becomes almost a pure shift. `calibrate.py` fits it from 81 control points, and its leave-one-out check shows the leftover error.

PMC Georgia stays in use until this is built. Nothing else depends on it.

---

## Automatic route (decided 23 Dec 2026: no manual Terrain Builder work)

**GameRealisticMap** (github.com/jetelain/ArmaRealMap) builds a finished Arma 3 terrain mod by itself:
- the heightmap from NASA SRTM, OpenStreetMap roads, buildings, forests and fences, and Sentinel-2 satellite imagery;
- all from one small config file;
- from the command line: `genmod` for the full mod, `genwrp` for the terrain file only, `gentb` for Terrain Builder files.

**Its terrain frame is UTM with the south-west corner pinned** (`TerrainAreaUTM`, read in its source on 23 Dec). That is exactly the frame `transform.json` already uses, so the transform is known before the map is even built. No landmarks to collect.

| Step | Tool | By hand? |
|---|---|---|
| 1. Config + transform | `tools/auto_map.py config`: writes `map/<name>.grma3m` and `config/transform.json` for the same south-west corner, to the millimetre | no |
| 2. Build the mod | `tools/auto_map.py build` runs GameRealisticMap's `genmod` | no. Waits minutes to hours |
| 3. DCS's own offset | The terrain dump (step 2 below) gives DCS's roads. `tools/auto_map.py align --fetch` slides the real roads (OpenStreetMap, via the Overpass API) over DCS's roads, finds the shift where they line up best, and writes it into `transform.json`. It refuses when under 25% of the roads overlap | no. Run DCS once for the dump |
| All three | `tools/make_map.ps1 -Lat 41.985 -Lon 44.115 -Name gori_dcs` | no |

**One-time setup on the PC:**
- install GameRealisticMap Studio and open it once, so it finds Arma 3 and writes its model list;
- install Arma 3 Tools and Mikero's PboProject. These are GameRealisticMap's own requirements.

**What players need:** the generated map mod, plus the GameRealisticMap asset mod it lists (Steam Workshop 2982306133 for the CentralEurope set). **VERIFY** the name.

**Asset sets:**
- `builtin:CentralEurope.grma3a` for Georgia/Caucasus;
- `builtin:Sahel.grma3a` for arid boxes (DCS Syria, and later any GWOT box).

**Heights come from SRTM, not DCS.** DCS's maps are also built from real elevation, so they should be close but not identical. The bridge already copes:
- jets and weapons work from height above ground;
- a ride-along helicopter is put on Arma's ground when it lands.

Later, if it matters: feed DCS's own heights to GameRealisticMap through its elevation source setting (an HTTP endpoint in its DEM format), served locally from `heights.asc`. Not built.

**Tested 23 Dec, offline only:**
- the config's south-west corner round-trips to `transform.json`'s origin within 1 mm;
- `align` finds a 12 m east / 7 m south shift to within 2 m on a synthetic DCS dump;
- it refuses with no roads.

GameRealisticMap itself hasn't been run here: it needs Windows and Arma 3.

The manual pipeline below stays as the fallback. It's also how to use DCS's exact heights and buildings.

## Pipeline (manual fallback)

| Step | Tool | Output | Status |
|---|---|---|---|
| 1. Pick the box | `calibrate.py origin` (as today), or any centre on any DCS map | centre lat/lon, size | exists |
| 2. **Dump DCS's ground** | `dcs/Scripts/Hooks/ArmaBridgeTerrainDump.lua` + `dcs/terrain_dump_ms.lua`; a request file; any mission on that map | `heights.asc`, `surface.asc`, `control.csv`, `scenery.csv`, `meta.json` | **written 23 Dec, tested on a fake DCS** |
| 3. Build the terrain | Terrain Builder: heightmap from `heights.asc` (convert in QGIS if TB won't read it directly). Satellite and surface masks from real imagery for that area, lined up with `control.csv`. `surface.asc` gives the road and water mask | Arma terrain mod | manual; **VERIFY** TB's heightmap import |
| 4. **Place DCS's buildings** | `tools/scenery_to_tb.py` with `config/scenery_map.json`: each DCS building, wall and bridge becomes an Arma object of similar size, at the same place and heading | Terrain Builder object list | **written 23 Dec, tested**; model names and TB import layout **VERIFY** |
| 5. Fit the transform | Fill `arma_ground_m` in `control.csv` from the built terrain, then `calibrate.py fit --landmarks control.csv` | `transform.json` and the error per point | exists; target **under 1 m RMS** |
| 6. DCS-side layer (optional) | Arma-only objects (walls, compounds the story needs) placed as DCS statics. The bridge already does this live near the aircraft (`static` messages); for a fixed layer, put them in the `.miz` | mission file | later |

### Step 2: the dump

- **Request file:** `Saved Games\DCS\ArmaBridge\terrain_request.lua`

  ```lua
  return { lat = 41.985, lon = 44.115, size = 16384, step = 4, scenery = true }
  ```

  `size = 16384, step = 4` gives 4097 × 4097 samples, the usual size for an Arma terrain heightmap.
- **Sampling:** the hook injects the mission-side library and asks for one row at a time, about 20 ms of work per frame, north row first.
  - Each row is `land.getHeight` and `land.getSurfaceType` along a line.
  - Scenery comes from `world.searchObjects` (SCENERY) over 1 km tiles: type name, position, heading, and footprint from the object's bounding box.
- **When it's done:**
  - the request file is renamed `terrain_request.done.lua`;
  - if the mission stops partway, the files are closed and the dump starts again next time.
- **`control.csv`:** 9 × 9 points with DCS lat/lon at their Arma x/y, already in `calibrate.py`'s landmarks format.
- **Hook state name:** the same `net.dostring_in("mission", …)` question as the bridge hook (Phase 0 Test 1). If the bridge hook needs a different state, change `STATE` at the top of this one too.

### Which box

The Gori box on Caucasus (free map) stays the plan. The rival setup uses DCS Syria south-west of Damascus, about 70 × 70 km. One 16 km box is a realistic first build. More boxes can follow, since each is just another dump.

---

## Phase 0 checks to add

| Check | How |
|---|---|
| The dump runs in DCS and finishes | One 2 km box with `step = 20`: about 10,000 heights, seconds. Then the full box |
| `land.getSurfaceType` gives roads (4) along DCS roads | Open `surface.asc` in QGIS over the F10 map |
| `world.searchObjects` returns scenery with useful type names and boxes | `scenery.csv` of the town edge, compared with the F10 map |
| Terrain Builder reads the heightmap and the object list | Import a 2 km test box and one object |
| Leftover error after the fit | `calibrate.py fit` on `control.csv`: under 1 m RMS |

## What this doesn't do

- **No textures or ground detail from DCS.** DCS exposes no imagery to scripts, so the satellite image and masks come from real-world imagery of the same place.
- **Trees aren't scenery objects** in the dump. Their placement would come from imagery or a forest mask.
- **Building interiors are Arma's.** A DCS house becomes an Arma house of a similar footprint, not the same model.
