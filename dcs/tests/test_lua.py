"""Run the DCS Lua against a stubbed DCS API (lupa).  python3 -m unittest test_lua -v"""
import json, os, unittest
try:
    import lupa.lua51 as lupa   # DCS runs Lua 5.1: test on the same version when lupa ships it
except ImportError:
    import lupa

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

STUB = r"""
log_lines = {}
env = { info = function(s) log_lines[#log_lines+1] = s end }
now = 100
timer = { getTime = function() return now end, scheduleFunction = function(f, a, t) sched[#sched+1] = {f=f, t=t} end }
sched = {}
world = { event = { S_EVENT_SHOT = 1, S_EVENT_SHOOTING_START = 23, S_EVENT_SHOOTING_END = 24, S_EVENT_DEAD = 8, S_EVENT_CRASH = 5, S_EVENT_PILOT_DEAD = 9 },
          addEventHandler = function(h) handler = h end }
coord = { LOtoLL = function(p) return 41.0 + p.x / 111000, 44.0 + p.z / 83000, p.y end,
          LLtoLO = function(lat, lon, a) return { x = (lat - 41.0) * 111000, y = 0, z = (lon - 44.0) * 83000 } end }
land = { getHeight = function(p) return 500 end }
Weapon = { Category = { SHELL = 0, MISSILE = 1, ROCKET = 2, BOMB = 3 } }
Unit = { Category = { AIRPLANE = 0 } }
function mkunit(name) return { getName = function() return name end, isExist = function() return true end,
  getDesc = function() return { category = 0 } end, getPoint = function() return { x = 0, y = 3000, z = 0 } end } end
jet = mkunit("HAWG 11")
proxy = mkunit("JTAC_PROXY")
placed = {}
Unit.getByName = function(n) if n == "JTAC_PROXY" then return proxy end return placed[n] end
coalition = { side = { BLUE = 2 }, getPlayers = function(s) return { jet } end,
  addGroup = function(c, cat, g) added[#added+1] = g
    for _, u in ipairs(g.units) do placed[u.name] = mkunit(u.name) end
    groups[g.name] = { destroy = function() destroyed[#destroyed+1] = g.name; groups[g.name] = nil end } end,
  addStaticObject = function() end }
groups = {}
destroyed = {}
added = {}
country = { id = { USA = 2, RUSSIA = 0 } }
Group = { Category = { GROUND = 2 }, getByName = function(n) return groups[n] end }
spots = {}
Spot = { createLaser = function(src, off, p, code)
           local s = { p = p, code = code, alive = true }
           function s:setPoint(q) self.p = q end
           function s:setCode(c) self.code = c end
           function s:destroy() self.alive = false end
           spots[#spots+1] = s; return s end,
         createInfraRed = function(src, off, p) local s = { p = p, ir = true, alive = true, src = src }; function s:setPoint(q) self.p = q end; function s:destroy() self.alive = false end; spots[#spots+1] = s; return s end }
texts = {}
trigger = { action = { smoke = function(p, c) smoked = c end, outTextForCoalition = function(s, t) texts[#texts+1] = t end, explosion = function(p, pw) boom = pw end } }
require = nil
"""


def lua():
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute(STUB)
    with open(os.path.join(ROOT, "bridge_ms.lua"), encoding="utf-8") as f:
        L.execute(f.read())
    return L


def _lua_table(L, d):
    """A Python dict as a Lua table (nested dicts and lists too; None = field absent)."""
    out = {}
    for k, v in d.items():
        if v is None:
            continue
        if isinstance(v, dict):
            v = L.table_from(_lua_table(L, v))
        elif isinstance(v, list):
            v = L.table_from(v)
        out[k] = v
    return out


class MissionScript(unittest.TestCase):
    def test_jet_death_reaches_arma_once(self):
        def deaths(setup, events):
            L = lua()
            L.execute(setup + "\nArmaBridge.pilot()")     # alive and seen once, as in any real sortie
            L.execute(events)
            out = L.eval("ArmaBridge.drain()")
            return [json.loads(x)["t"] for x in out.split("\n") if x] if out else []
        # the dead aircraft has already left the player list when DCS reports it
        self.assertEqual(deaths("", "coalition.getPlayers = function() return {} end; "
                                    "handler:onEvent({ id = world.event.S_EVENT_CRASH, initiator = jet })"), ["jetdead"])
        # DEAD, CRASH and PILOT_DEAD for one loss: Arma hears it once
        self.assertEqual(deaths("", "for _, e in ipairs({8, 5, 9}) do handler:onEvent({ id = e, initiator = jet }) end"), ["jetdead"])
        # a mission that names the pilot's unit
        self.assertEqual(deaths("ArmaBridge.cfg.pilot_unit = 'HAWG 11'; Unit.getByName = function(n) if n == 'HAWG 11' then return jet end end",
                                "handler:onEvent({ id = world.event.S_EVENT_DEAD, initiator = jet })"), ["jetdead"])
        # someone else's aircraft
        self.assertEqual(deaths("", "handler:onEvent({ id = world.event.S_EVENT_DEAD, initiator = mkunit('VIPER 21') })"), [])

    def test_loops_survive_errors(self):
        L = lua()
        # every scheduled loop is guarded: with the DCS API broken under them they still reschedule
        L.execute("""
          coalition.getPlayers = function() error("api broke") end
          world.searchObjects = function() error("api broke") end
          env.mission = nil
          results = {}
          for i, s in ipairs(sched) do results[i] = s.f(nil, now) end
        """)
        n = L.eval("#sched")
        self.assertGreaterEqual(n, 2)   # weapons and strobe (receive needs a socket)
        for i in range(1, n + 1):
            self.assertIsInstance(L.eval(f"results[{i}]"), (int, float), f"loop {i} stopped rescheduling")
        # a loop that throws: logged once, shown once, rescheduled a second later
        L.execute("""
          log_lines = {}; texts = {}
          g = ArmaBridge.guarded("test", function() error("boom") end)
          r1 = g(nil, 50); r2 = g(nil, 51)
        """)
        self.assertEqual(L.eval("r1"), 51)
        self.assertEqual(L.eval("r2"), 52)
        logs = [L.eval(f"log_lines[{i}]") for i in range(1, L.eval("#log_lines") + 1)]
        self.assertEqual(sum("loop test failed" in x for x in logs), 1, logs)
        self.assertEqual(L.eval("#texts"), 1)
        # an event that throws is caught and logged
        L.execute("log_lines = {}; handler:onEvent({ id = world.event.S_EVENT_SHOT, initiator = jet, weapon = 'not a weapon' })")
        L.execute("handler:onEvent(nil)")

    def test_every_arma_command_survives_bad_input(self):
        import random
        rnd = random.Random(7)
        cmds = ["laser", "laseroff", "ir", "iroff", "strobe", "strobeoff", "smoke", "notice", "hit",
                "unit", "unitgone", "static"]
        good = {"id": "SABER 11", "lat": 41.01, "lon": 44.02, "h": 2, "code": 1688, "mode": "flash", "color": "red",
                "dmg": 0.3, "by": "9K38", "side": "red", "kind": "inf_rifle", "llat": 41.011, "llon": 44.021,
                "type": "House", "text": "hello", "x": 1, "y": 2}
        nasty = [None, "", "x", -1, 0, 1e300, -1e300, True, [], {"a": 1}, "\\"]
        L = lua()
        L.execute("log_lines = {}")
        for i in range(4000):
            m = {"t": rnd.choice(cmds)}
            for k, v in good.items():
                r = rnd.random()
                if r < 0.55: m[k] = v
                elif r < 0.75: m[k] = rnd.choice(nasty)
            L.execute("ArmaBridge.cmd(...)", L.table_from(_lua_table(L, m)))
        logs = [L.eval(f"log_lines[{i}]") or "" for i in range(1, L.eval("#log_lines") + 1)]
        crashes = [x for x in logs if "failed:" in x]
        # broken messages are refused with the field named; none gets as far as a Lua error
        self.assertEqual(crashes, [], crashes[:3])
        self.assertTrue(any("refused: no lat" in x for x in logs))
        # and a complete, well-formed message of each kind never fails
        L.execute("log_lines = {}")
        for c in cmds:
            L.execute("ArmaBridge.cmd(...)", L.table_from(_lua_table(L, dict(good, t=c))))
        logs = [L.eval(f"log_lines[{i}]") or "" for i in range(1, L.eval("#log_lines") + 1)]
        self.assertEqual([x for x in logs if "failed" in x], [], "a good message failed")
        self.fuzz_failures = crashes

    def test_strobe(self):
        L = lua()
        L.execute("spots = {}; added = {}")               # drop whatever load-time code made
        L.execute("""
          ArmaBridge.cmd({ t = "strobe", id = "SABER 11", lat = 41.01, lon = 44.02, mode = "flash" })
          sched = {}
        """)
        self.assertEqual(L.eval("#added"), 1)                       # one source unit, spawned at the JTAC
        self.assertEqual(L.eval("added[1].units[1].type"), "Soldier M4")
        self.assertEqual(L.eval("ArmaBridge.strobes['SABER 11'].mode"), "flash")
        # lit part of the cycle: spot is created, pointing straight up from the JTAC
        L.execute("now = ArmaBridge.strobes['SABER 11'].t0 + 0.05; ArmaBridge.strobes['SABER 11'].last = now; ArmaBridge.tickStrobe(nil, now)")
        self.assertEqual(L.eval("#spots"), 1)
        self.assertTrue(L.eval("spots[1].alive"))
        self.assertAlmostEqual(L.eval("spots[1].p.y - ArmaBridge.strobes['SABER 11'].p.y"), 120, places=3)
        self.assertAlmostEqual(L.eval("spots[1].p.x - ArmaBridge.strobes['SABER 11'].p.x"), 0, places=3)
        # dark part of the cycle: spot destroyed
        L.execute("now = ArmaBridge.strobes['SABER 11'].t0 + 0.5; ArmaBridge.strobes['SABER 11'].last = now; ArmaBridge.tickStrobe(nil, now)")
        self.assertFalse(L.eval("spots[1].alive"))
        # next cycle: a new spot
        L.execute("now = ArmaBridge.strobes['SABER 11'].t0 + 1.5 + 0.05; ArmaBridge.strobes['SABER 11'].last = now; ArmaBridge.tickStrobe(nil, now)")
        self.assertEqual(L.eval("#spots"), 2)
        self.assertTrue(L.eval("spots[2].alive"))
        # refresh with a small move: same unit; a big move: new unit at the new spot, old one destroyed
        L.execute('ArmaBridge.cmd({ t = "strobe", id = "SABER 11", lat = 41.01005, lon = 44.02 })')
        self.assertEqual(L.eval("#added"), 1)
        L.execute('ArmaBridge.cmd({ t = "strobe", id = "SABER 11", lat = 41.02, lon = 44.02 })')
        self.assertEqual(L.eval("#added"), 2)
        self.assertEqual(L.eval("destroyed[1]"), "ABSTROBE_1")
        self.assertFalse(L.eval("spots[2].alive"))                  # old beam dropped with the old source
        # steady mode stays lit through the dark part of the cycle
        L.execute('ArmaBridge.cmd({ t = "strobe", id = "SABER 11", lat = 41.02, lon = 44.02, mode = "steady" })')
        L.execute("now = ArmaBridge.strobes['SABER 11'].t0 + 0.9; ArmaBridge.strobes['SABER 11'].last = now; ArmaBridge.tickStrobe(nil, now)")
        self.assertTrue(L.eval("ArmaBridge.strobes['SABER 11'].spot ~= nil"))
        # off: beam and unit gone
        L.execute('ArmaBridge.cmd({ t = "strobeoff", id = "SABER 11" })')
        self.assertTrue(L.eval("next(ArmaBridge.strobes) == nil"))
        self.assertEqual(L.eval("destroyed[#destroyed]"), "ABSTROBE_2")

    def test_strobe_timeout_and_cap(self):
        L = lua()
        L.execute("spots = {}; added = {}")
        L.execute('ArmaBridge.cmd({ t = "strobe", id = "A", lat = 41.01, lon = 44.02, mode = "steady" })')
        L.execute("local s = ArmaBridge.strobes.A; now = s.last + 1; ArmaBridge.tickStrobe(nil, now)")
        self.assertTrue(L.eval("ArmaBridge.strobes.A.spot ~= nil"))
        L.execute("local s = ArmaBridge.strobes.A; now = s.last + 4.5; ArmaBridge.tickStrobe(nil, now)")   # Arma went quiet
        self.assertTrue(L.eval("ArmaBridge.strobes.A == nil"))
        self.assertFalse(L.eval("spots[1].alive"))
        for i in range(6):
            L.execute(f'ArmaBridge.cmd({{ t = "strobe", id = "U{i}", lat = 41.01, lon = 44.02 }})')
        self.assertEqual(L.eval("(function() local n = 0 for _ in pairs(ArmaBridge.strobes) do n = n + 1 end return n end)()"), 4)

    def test_syntax_all(self):
        L = lupa.LuaRuntime()
        chk = L.eval("function(s) local f, e = (loadstring or load)(s) return f ~= nil, e end")
        for rel in ("bridge_ms.lua", "Scripts/ArmaBridgeExport.lua", "Scripts/Hooks/ArmaBridge.lua", "ArmaBridge_OpsGraphics.lua"):
            with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
                ok, err = chk(f.read())
            self.assertTrue(ok, f"{rel}: {err}")

    def test_weapon_lifecycle(self):
        L = lua()
        self.assertEqual(L.eval("ArmaBridge.mode"), "hook")
        L.execute("""
          wexist = true
          wpt = { x = 1000, y = 2500, z = 2000 }
          w = { id_ = 77, getPoint = function() return wpt end, getVelocity = function() return { x = 10, y = -50, z = 150 } end,
                isExist = function() return wexist end, getTypeName = function() return "GBU_12" end,
                getDesc = function() return { category = Weapon.Category.BOMB } end }
          handler:onEvent({ id = world.event.S_EVENT_SHOT, initiator = jet, weapon = w })
          now = 101; ArmaBridge.tickWeapons(nil, now)
          wpt = { x = 1100, y = 600, z = 2300 }
          now = 102; ArmaBridge.tickWeapons(nil, now)
          wexist = false
          now = 103; ArmaBridge.tickWeapons(nil, now)
          handler:onEvent({ id = world.event.S_EVENT_SHOOTING_START, initiator = jet, weapon_name = "GAU8_30_HE" })
        """)
        out = L.eval("ArmaBridge.drain()").split("\n")
        msgs = [json.loads(s) for s in out]
        self.assertEqual([m["t"] for m in msgs], ["wshot", "wpos", "wpos", "wimp", "gun"])
        self.assertEqual(msgs[0]["type"], "GBU_12")
        self.assertEqual(msgs[0]["cat"], "bomb")
        self.assertEqual(msgs[1]["vel"], [10, 150, -50])          # north, east, up
        self.assertAlmostEqual(msgs[3]["lat"], 41.0 + 1100 / 111000, places=6)  # last known point
        self.assertEqual([m["seq"] for m in msgs], [1, 2, 3, 4, 5])
        self.assertTrue(msgs[4]["on"])
        self.assertEqual(L.eval("ArmaBridge.drain()"), "")

    def test_laser_code_check(self):
        L = lua()
        for c, ok in [(1688, True), (1111, True), (1788, True), (1110, False), (1789, False),
                      (1888, False), (1609, False), (2111, False), ("x", False), (1688.5, False)]:
            v = repr(c) if not isinstance(c, str) else '"%s"' % c
            self.assertEqual(L.eval("ArmaBridge.validCode(%s)" % v), ok, c)
        L.execute("""
          ArmaBridge.cmd({ t = "laser", id = "SABER 11", lat = 41.01, lon = 44.02, code = 1888 })
          ArmaBridge.cmd({ t = "laser", id = "SABER 11", lat = 41.02, lon = 44.02, code = 1888 })
        """)
        self.assertEqual(L.eval("spots[1].code"), 1688)          # fell back to the default
        self.assertEqual(L.eval("#texts"), 1)                    # pilot warned once, not every update
        self.assertIn("1888", L.eval("texts[1]"))

    def test_commands(self):
        L = lua()
        L.execute("""
          ArmaBridge.cmd({ t = "laser", id = "SABER 11", lat = 41.01, lon = 44.02, code = 1688 })
          ArmaBridge.cmd({ t = "laser", id = "SABER 11", lat = 41.02, lon = 44.02, code = 1688 })
          ArmaBridge.cmd({ t = "laseroff", id = "SABER 11" })
          ArmaBridge.cmd({ t = "ir", lat = 41.0, lon = 44.0 })
          ArmaBridge.cmd({ t = "smoke", lat = 41.0, lon = 44.0, color = "red" })
          ArmaBridge.cmd({ t = "notice", text = "BINGO" })
          ArmaBridge.cmd({ t = "hit", dmg = 0.5 })
          ArmaBridge.cmd({ t = "unit", id = 5, side = "red", kind = "tank", lat = 41.0, lon = 44.0, hdg = 90 })
          ArmaBridge.cmd({ t = "unit", id = 5, side = "red", kind = "tank", lat = 41.0001, lon = 44.0, hdg = 90 })
          ArmaBridge.cmd({ t = "bogus" })
        """)
        self.assertEqual(L.eval("#spots"), 2)                    # one laser (moved, not recreated) + one IR
        self.assertFalse(L.eval("spots[1].alive"))              # laseroff destroyed it
        self.assertAlmostEqual(L.eval("spots[1].p.x"), 0.02 * 111000, places=3)
        self.assertEqual(L.eval("spots[1].code"), 1688)
        self.assertEqual(L.eval("smoked"), 1)
        self.assertEqual(L.eval("texts[1]"), "ARMA: BINGO")
        self.assertEqual(L.eval("boom"), 20)
        self.assertEqual(L.eval("#added"), 1)                   # small move: no respawn
        self.assertEqual(L.eval("added[1].units[1].type"), "T-72B")

    def test_decoder(self):
        L = lua()
        m = L.eval("""ArmaBridge.decode('{"t":"laser","id":"A \\\\"B\\\\"","lat":41.5,"lon":-44.25e0,"code":1688,"on":true,"v":[1,2,3],"o":{}}')""")
        self.assertEqual(m["t"], "laser")
        self.assertEqual(m["id"], 'A "B"')
        self.assertEqual(m["lon"], -44.25)
        self.assertEqual(m["code"], 1688)
        self.assertEqual(list(m["v"].values()), [1, 2, 3])

    def test_export_jet_json(self):
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute(r"""
          sent = {}
          lfs = { currentdir = function() return "C:/DCS/" end, writedir = function() return "C:/SG/" end }
          package.preload.socket = function() return { udp = function() return {
              settimeout = function() end, sendto = function(self, s) sent[#sent+1] = s end, close = function() end } end } end
          t = 10
          LoGetModelTime = function() return t end
          LoGetSelfData = function() return { Name = "A-10C_2", LatLongAlt = { Lat = 41.98, Long = 44.11, Alt = 1500 }, Heading = 1.5, Pitch = -0.1, Bank = 0.2 } end
          LoGetVectorVelocity = function() return { x = 5, y = -2, z = 150 } end
          LoGetMechInfo = function() return { gear = { value = 0 }, flaps = { value = 0.5 } } end
          LoGetAltitudeAboveGroundLevel = function() return 900 end
          LoGetPilotName = function() return 'Buddy "Hog" \\ L' end   -- a quote and a backslash in the callsign
          prev_called = 0
          LuaExportAfterNextFrame = function() prev_called = prev_called + 1 end
        """)
        with open(os.path.join(ROOT, "Scripts", "ArmaBridgeExport.lua"), encoding="utf-8") as f:
            L.execute(f.read())
        L.execute("LuaExportStart(); LuaExportAfterNextFrame(); t = 10.01; LuaExportAfterNextFrame(); t = 10.04; LuaExportAfterNextFrame()")
        msgs = [json.loads(L.eval(f"sent[{i}]")) for i in range(1, L.eval("#sent") + 1)]
        self.assertEqual([m["t"] for m in msgs], ["hello", "jet", "jet"])   # 10.01 skipped (30 Hz)
        self.assertEqual((msgs[0]["pilot"], msgs[0]["airframe"]), ('Buddy "Hog" \\ L', "A-10C_2"))   # escaped, valid JSON
        j = msgs[1]
        self.assertEqual(j["vel"], [5, 150, -2])
        self.assertAlmostEqual(j["hdg"], 1.5)
        self.assertEqual(j["flaps"], 0.5)
        self.assertEqual(L.eval("prev_called"), 3)     # chained the previous export function
        # a nan or inf from DCS must not turn the update into invalid JSON
        L.execute("LoGetVectorVelocity = function() return { x = 0/0, y = 1/0, z = 150 } end; t = 11; LuaExportAfterNextFrame()")
        last = json.loads(L.eval("sent[#sent]"))
        self.assertEqual(last["vel"], [0, 150, 0])

    def test_mission_numbers_keep_precision(self):
        L = lupa.LuaRuntime()
        L.execute(STUB)
        with open(os.path.join(ROOT, "bridge_ms.lua"), encoding="utf-8") as f:
            L.execute(f.read())
        # 41.9841853 must survive to about 1 cm, not be cut to 41.98419 (about 1 m)
        self.assertAlmostEqual(float(L.eval("ArmaBridge.json(41.9841853)")), 41.9841853, places=7)
        self.assertEqual(L.eval("ArmaBridge.json(0/0)"), "0")


HOOK_STUB = r"""
logs = {}
log = { INFO = 1, WARNING = 2, ERROR = 3, write = function(_, lvl, s) logs[#logs + 1] = s end }
lfs = { currentdir = function() return "." end }
inbox, sent, pushed = {}, {}, {}
bind_ok = true
local function udp()
  local u = {}
  function u:settimeout() end
  function u:setsockname() if bind_ok then return 1 else return nil, "address already in use" end end
  function u:receive() return table.remove(inbox, 1) end
  function u:sendto(s) sent[#sent + 1] = s end
  function u:close() end
  return u
end
package.preload["socket"] = function() return { udp = udp } end
model_t = 0
DCS = { getModelTime = function() return model_t end, setUserCallbacks = function(h) hook = h end }
net = {
  json2lua = function(s) if s:sub(1, 1) ~= "{" then error("not json") end return { t = "hb" } end,
  dostring_in = function(state, code) if code:find("drain") then return drained or "" end; pushed[#pushed + 1] = code; return "" end,
}
"""


class Hook(unittest.TestCase):
    def load(self, bind_ok=True):
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute(HOOK_STUB)
        L.execute(f"bind_ok = {'true' if bind_ok else 'false'}")
        with open(os.path.join(ROOT, "Scripts", "Hooks", "ArmaBridge.lua"), encoding="utf-8") as f:
            L.execute(f.read())
        L.execute("hook.onSimulationStart()")
        return L

    def test_bad_json_and_errors_never_stop_the_relay(self):
        L = self.load()
        L.execute("""
          inbox = { "garbage", '{"t":"hb"}', "also garbage" }
          drained = '{"t":"jet"}\\n{"t":"cm"}'
          model_t = 1; hook.onSimulationFrame()
        """)
        self.assertEqual(L.eval("#pushed"), 1)             # the good message went into the mission
        self.assertEqual(L.eval("#sent"), 2)               # both queued lines went to Arma
        # an error inside the frame is logged once, and the next frame still runs
        L.execute("net.dostring_in = function() error('mission state gone') end; model_t = 2; hook.onSimulationFrame(); model_t = 3; hook.onSimulationFrame()")
        logs = [L.eval(f"logs[{i}]") for i in range(1, L.eval("#logs") + 1)]
        self.assertEqual(sum("hook frame failed" in x for x in logs), 1, logs)

    def test_port_in_use_is_said(self):
        L = self.load(bind_ok=False)
        logs = [L.eval(f"logs[{i}]") for i in range(1, L.eval("#logs") + 1)]
        self.assertTrue(any("can't listen" in x for x in logs), logs)
        L.execute("drained = '{\"t\":\"jet\"}'; model_t = 1; hook.onSimulationFrame()")
        self.assertEqual(L.eval("#sent"), 1)               # sending to Arma still works


if __name__ == "__main__":
    unittest.main()
