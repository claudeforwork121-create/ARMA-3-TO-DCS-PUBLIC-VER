"""The terrain dump (hook + mission side) against a fake DCS.  python3 -m unittest test_terrain -v"""
import csv, io as pyio, json, os, shutil, tempfile, unittest
try:
    import lupa.lua51 as lupa
except ImportError:
    import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
DCS = os.path.dirname(HERE)

STUB = r"""
-- one Lua state plays both the hook environment and the mission environment
coord = { LLtoLO = function(lat, lon, a) return { x = (lat - 41.0) * 111000, y = 0, z = (lon - 44.0) * 83000 } end,
          LOtoLL = function(p) return 41.0 + p.x / 111000, 44.0 + p.z / 83000, p.y end }
land = { getHeight = function(p) return 500 + p.x * 0.001 + p.y * 0.002 end,
         getSurfaceType = function(p) if math.abs(p.y - 83000 * 0.115) < 3 then return 4 end return 1 end,
         SurfaceType = { LAND = 1, SHALLOW_WATER = 2, WATER = 3, ROAD = 4, RUNWAY = 5 } }
env = { mission = { theatre = "Caucasus" } }
Object = { Category = { SCENERY = 5 } }
world = { VolumeType = { BOX = 2 }, searchObjects = function(cat, vol, h)
  local mn, mx = vol.params.min, vol.params.max
  -- one building in the box's centre tile, one with a broken API
  local bx, bz = 0.985 * 111000, 0.115 * 83000
  if bx >= mn.x and bx < mx.x and bz >= mn.z and bz < mx.z then
    h({ getPoint = function() return { x = bx, y = 510, z = bz } end,
        getPosition = function() return { x = { x = 1, y = 0, z = 0 } } end,
        getDesc = function() return { box = { min = { x = -5, y = 0, z = -4 }, max = { x = 5, y = 7, z = 4 } } } end,
        getTypeName = function() return "house,1" end })
    h({ getPoint = function() error("gone") end })
  end
  return 2 end }
logged = {}
log = { INFO = 1, ERROR = 2, write = function(s, l, m) logged[#logged + 1] = m end }
DCS = { setUserCallbacks = function(t) hooks = t end }
net = { dostring_in = function(state, code)
  local f, err = loadstring(code)
  if not f then return err, false end
  local ok, res = pcall(f)
  if not ok then return tostring(res), false end
  return res == nil and "" or tostring(res), true end }
lfs = { writedir = function() return WRITEDIR end, mkdir = function(p) end }
"""


class TerrainDump(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.wd = self.dir + "/"
        os.makedirs(self.wd + "ArmaBridge/terrain")
        os.makedirs(self.wd + "Scripts/ArmaBridge")
        shutil.copy(os.path.join(DCS, "terrain_dump_ms.lua"), self.wd + "Scripts/ArmaBridge/terrain_dump_ms.lua")
        self.L = lupa.LuaRuntime(unpack_returned_tuples=True)
        self.L.execute(STUB)
        self.L.globals().WRITEDIR = self.wd
        with open(os.path.join(DCS, "Scripts/Hooks/ArmaBridgeTerrainDump.lua"), encoding="utf-8") as f:
            self.L.execute(f.read())

    def tearDown(self):
        shutil.rmtree(self.dir)

    def run_dump(self, req, frames=20000):
        with open(self.wd + "ArmaBridge/terrain_request.lua", "w") as f:
            f.write(req)
        self.L.execute("hooks.onSimulationStart()")
        for _ in range(frames):
            self.L.execute("hooks.onSimulationFrame()")
            if os.path.exists(self.wd + "ArmaBridge/terrain_request.done.lua"):
                return True
        return False

    def test_full_dump(self):
        self.assertTrue(self.run_dump("return { lat = 41.985, lon = 44.115, size = 2000, step = 20, scenery = true }"),
                        list(self.L.globals().logged.values()))
        out = self.wd + "ArmaBridge/terrain/"
        with open(out + "heights.asc") as f:
            lines = f.read().splitlines()
        self.assertEqual(lines[0], "ncols 101")
        self.assertEqual(lines[1], "nrows 101")
        self.assertEqual(lines[4], "cellsize 20")
        rows = [list(map(float, l.split())) for l in lines[6:]]
        self.assertEqual(len(rows), 101)
        self.assertTrue(all(len(r) == 101 for r in rows))
        # north row first: height grows with DCS x (north), so the first row is the highest
        self.assertGreater(rows[0][0], rows[-1][0])
        # and with DCS z (east): left to right
        self.assertGreater(rows[0][-1], rows[0][0])
        # the exact value at the south-west corner
        with open(out + "meta.json") as fh:
            meta = json.load(fh)
        self.assertEqual(meta["n"], 101)
        self.assertEqual(meta["theatre"], "Caucasus")
        self.assertAlmostEqual(rows[-1][0], 500 + meta["x0"] * 0.001 + meta["z0"] * 0.002, places=1)
        # the road down the middle shows in the surface grid
        with open(out + "surface.asc") as f:
            srows = [l.split() for l in f.read().splitlines()[6:]]
        self.assertIn("4", srows[50])
        # control points: calibrate.py's columns, 81 of them, Arma x/y spanning the box
        with open(out + "control.csv") as fh:
            rows_cp = [r for r in csv.reader(fh) if r and not r[0].startswith("#")]
        self.assertEqual(rows_cp[0], ["name", "lat", "lon", "arma_x", "arma_y", "dcs_ground_m", "arma_ground_m", "use"])
        self.assertEqual(len(rows_cp) - 1, 81)
        xs = [float(r[3]) for r in rows_cp[1:]]
        self.assertEqual((min(xs), max(xs)), (0.0, 2000.0))
        # tools/calibrate.py reads it as landmarks
        import importlib.util, sys
        spec = importlib.util.spec_from_file_location("calibrate", os.path.join(os.path.dirname(DCS), "tools", "calibrate.py"))
        cal = importlib.util.module_from_spec(spec); sys.modules["calibrate"] = cal; spec.loader.exec_module(cal)
        marks = cal.read_landmarks(out + "control.csv")
        self.assertEqual(len(marks), 81)
        self.assertIsNotNone(marks[0]["dcs_h"])
        # scenery: the good building, with its comma cleaned out; the broken one skipped
        with open(out + "scenery.csv") as fh:
            sc = list(csv.reader(fh))
        self.assertEqual(sc[0][0], "arma_x")
        self.assertEqual(len(sc), 2)
        self.assertEqual(sc[1][3], "house 1")
        self.assertEqual([float(v) for v in sc[1][5:8]], [10.0, 8.0, 7.0])
        self.assertAlmostEqual(float(sc[1][0]), 1000.0, delta=25)

    def test_no_request_does_nothing(self):
        self.L.execute("hooks.onSimulationStart(); for i = 1, 10 do hooks.onSimulationFrame() end")
        self.assertFalse(os.path.exists(self.wd + "ArmaBridge/terrain/heights.asc"))

    def test_bad_requests_are_logged_not_crashing(self):
        for req in ["return 5", "this is not lua", "return { lat = 41, lon = 44, size = 10, step = 4 }"]:
            with open(self.wd + "ArmaBridge/terrain_request.lua", "w") as f:
                f.write(req)
            self.L.execute("logged = {}; hooks.onSimulationStart(); hooks.onSimulationFrame()")
            self.assertTrue(len(self.L.globals().logged) >= 1, req)

    def test_stopping_midway_closes_files(self):
        with open(self.wd + "ArmaBridge/terrain_request.lua", "w") as f:
            f.write("return { lat = 41.985, lon = 44.115, size = 4000, step = 4 }")
        self.L.execute("hooks.onSimulationStart(); hooks.onSimulationFrame(); hooks.onSimulationStop()")
        self.assertTrue(os.path.exists(self.wd + "ArmaBridge/terrain_request.lua"), "request kept: it starts again next mission")
        self.L.execute("hooks.onSimulationFrame()")   # nothing running, no error


if __name__ == "__main__":
    unittest.main()
