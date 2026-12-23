"""Run the DCS Lua against a stubbed DCS API (lupa).  python3 -m unittest test_lua -v"""
import json, math, os, unittest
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
Unit = { Category = { AIRPLANE = 0, HELICOPTER = 1 } }
function mkunit(name) return { getName = function() return name end, isExist = function() return true end,
  getDesc = function() return { category = 0 } end, getPoint = function() return { x = 0, y = 3000, z = 0 } end } end
jet = mkunit("HAWG 11")
proxy = mkunit("JTAC_PROXY")
placed = {}
Unit.getByName = function(n) if n == "JTAC_PROXY" then return proxy end return placed[n] end
coalition = { side = { BLUE = 2 }, getPlayers = function(s) return { jet } end,
  addGroup = function(c, cat, g) added[#added+1] = g
    for _, u in ipairs(g.units) do placed[u.name] = mkunit(u.name) end
    local u1 = g.units[1]
    local pos = { x = u1.x, y = 0, z = u1.y }
    local ctrl = { tasks = {}, options = {}, commands = {} }
    function ctrl:setTask(t) self.tasks[#self.tasks + 1] = t end
    function ctrl:setOption(k, v) self.options[k] = v end
    function ctrl:setCommand(c) self.commands[#self.commands + 1] = c end
    local unit = { pos = pos, isExist = function() return true end, getPoint = function(self) return pos end }
    groups[g.name] = { unit = unit, ctrl = ctrl, getUnit = function(self, i) return unit end, getController = function(self) return ctrl end,
      destroy = function() destroyed[#destroyed+1] = g.name; groups[g.name] = nil end } end,
  addStaticObject = function() end }
groups = {}
destroyed = {}
added = {}
country = { id = { USA = 2, RUSSIA = 0 } }
Group = { Category = { GROUND = 2 }, getByName = function(n) return groups[n] end }
AI = { Option = { Ground = { id = { ROE = 0, ALARM_STATE = 9 }, val = { ROE = { WEAPON_HOLD = 4 }, ALARM_STATE = { GREEN = 1 } } } } }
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
    # start-up banner off the screen log; link counts as up, so tests see only their own texts
    L.execute("texts = {}; ArmaBridge.lastArma = 0")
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
        self.assertGreaterEqual(n, 5)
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
        cmds = ["laser", "laseroff", "ir", "iroff", "strobe", "strobeoff", "smoke", "notice", "hit", "mwarn",
                "unit", "unitgone", "static", "hb"]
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

    def test_mission_reports_map(self):
        L = lua()
        L.execute("env.mission = { theatre = 'Caucasus' }; nxt = ArmaBridge.tickMission(nil, 50)")
        m = json.loads(L.eval("ArmaBridge.drain()"))
        self.assertEqual((m["t"], m["map"]), ("mission", "Caucasus"))
        self.assertEqual(L.eval("nxt"), 55)                    # every 5 s

    def test_buildings_both_ways(self):
        L = lua()
        L.execute("""
          Object = { Category = { SCENERY = 5 } }
          world.VolumeType = { SPHERE = 1 }
          dcs_bldgs = { { x = 1110, z = 0, h = 8 } }            -- DCS has one building, at lat +0.01
          world.searchObjects = function(cat, vol, fn)
            for i, b in ipairs(dcs_bldgs) do
              local dx, dz = b.x - vol.params.point.x, b.z - vol.params.point.z
              if dx * dx + dz * dz <= vol.params.radius ^ 2 then
                local o = { getName = function() return "dcs" .. i end, getPoint = function() return { x = b.x, y = 0, z = b.z } end,
                            getDesc = function() return { box = { min = { y = 0 }, max = { y = b.h } } } end }
                if fn(o) == false then return end
              end
            end
          end
          statics = {}
          coalition.addStaticObject = function(c, t)
            if t.type == "Nope" then error("unknown type") end
            statics[#statics + 1] = t
          end
          -- Arma building where DCS has one: skipped; one where DCS has none: placed
          ArmaBridge.cmd({ t = "static", id = 1, kind = "bldg_small", lat = 41.01, lon = 44.0, hdg = 90, len = 12, wid = 8 })
          ArmaBridge.cmd({ t = "static", id = 2, kind = "bldg_large", lat = 41.03, lon = 44.0, hdg = 0, len = 30, wid = 20 })
          ArmaBridge.cmd({ t = "static", id = 2, kind = "bldg_large", lat = 41.03, lon = 44.0 })     -- repeat: once only
          ArmaBridge.cfg.static_types.tower = "Nope"
          ArmaBridge.cmd({ t = "static", id = 3, kind = "tower", lat = 41.04, lon = 44.0 })
          ArmaBridge.cmd({ t = "static", id = 4, kind = "tower", lat = 41.05, lon = 44.0 })          -- bad type not retried
          nxt = ArmaBridge.tickBldg(nil, 7)
        """)
        self.assertEqual(L.eval("#statics"), 1)
        self.assertEqual(L.eval("statics[1].type"), "Garage A")
        self.assertEqual(L.eval("statics[1].category"), "Fortifications")
        self.assertAlmostEqual(L.eval("statics[1].x"), 0.03 * 111000, places=3)
        self.assertTrue(L.eval("ArmaBridge.statics.bad.Nope"))
        m = json.loads(L.eval("ArmaBridge.drain()"))
        self.assertEqual(m["t"], "bldg")
        self.assertEqual(len(m["pts"]), 1)
        self.assertAlmostEqual(m["pts"][0][0], 41.01, places=6)
        self.assertEqual(m["pts"][0][2], 8)
        self.assertEqual(L.eval("nxt"), 27)
        L.execute("ArmaBridge.tickBldg(nil, 27)")
        self.assertEqual(L.eval("ArmaBridge.drain()"), "")      # already sent

    def test_impact_height_and_direction(self):
        """A weapon that vanishes above ground keeps its height; one about to land is carried to the ground."""
        for y, vy, want in ((506, -10, 6), (506, -200, 0)):
            L = lua()
            L.execute(f"""
              gone = false
              w = {{ id_ = 5, getPoint = function() return {{ x = 0, y = {y}, z = 0 }} end,
                    getVelocity = function() return {{ x = 0, y = {vy}, z = 300 }} end,
                    isExist = function() return not gone end, getTypeName = function() return "AGM_114K" end,
                    getDesc = function() return {{ category = Weapon.Category.MISSILE }} end }}
              handler:onEvent({{ id = world.event.S_EVENT_SHOT, initiator = jet, weapon = w }})
              now = 101; nxt = ArmaBridge.tickWeapons(nil, now)
              gone = true; now = 101.02; ArmaBridge.tickWeapons(nil, now)
            """)
            self.assertAlmostEqual(L.eval("nxt"), 101.02)          # low: checked every 0.02 s
            m = [json.loads(x) for x in L.eval("ArmaBridge.drain()").split("\n")][-1]
            self.assertEqual(m["t"], "wimp")
            self.assertAlmostEqual(m["agl"], want, places=6)
            self.assertEqual(m["vel"], [0, 300, vy])                # north, east, up

    def test_laser_height(self):
        L = lua()
        L.execute('ArmaBridge.cmd({ t = "laser", id = "A", lat = 41.01, lon = 44.02, code = 1688, h = 5.5 })')
        self.assertAlmostEqual(L.eval("spots[1].p.y"), 505.5)
        L.execute('ArmaBridge.cmd({ t = "laser", id = "A", lat = 41.01, lon = 44.02, code = 1688 })')
        self.assertAlmostEqual(L.eval("spots[1].p.y"), 500)

    def test_helicopter_pilot(self):
        L = lua()
        L.execute("""
          jet.getDesc = function() return { category = Unit.Category.HELICOPTER } end
          handler:onEvent({ id = world.event.S_EVENT_SHOOTING_START, initiator = jet, weapon_name = "" })
          handler:onEvent({ id = world.event.S_EVENT_SHOOTING_END, initiator = jet, weapon_name = "M230_HEDP M789" })
        """)
        msgs = [json.loads(s) for s in L.eval("ArmaBridge.drain()").split("\n")]
        self.assertEqual([(m["t"], m["on"], m["type"]) for m in msgs],
                         [("gun", True, "M230"), ("gun", False, "M230_HEDP M789")])

    def test_both_aircraft_whole_sortie(self):
        """The same sortie for each aircraft: launch, track and impact of its own weapon, gun on and
        off (named, or the right default when DCS gives no name), and being shot down."""
        cases = [
            ("A-10C_2", "AIRPLANE", "GBU_12", "BOMB", "bomb", "GAU8"),
            ("A-10C_2", "AIRPLANE", "AGM_65D", "MISSILE", "missile", "GAU8"),
            ("A-10C_2", "AIRPLANE", "HYDRA_70_M151", "ROCKET", "rocket", "GAU8"),
            ("AH-64D_BLK_II", "HELICOPTER", "AGM_114K", "MISSILE", "missile", "M230"),
            ("AH-64D_BLK_II", "HELICOPTER", "HYDRA_70_M151", "ROCKET", "rocket", "M230"),
        ]
        for airframe, cat, weapon, wcat, wcatname, gun in cases:
            with self.subTest(airframe=airframe, weapon=weapon):
                L = lua()
                L.execute(f"""
                  jet.getDesc = function() return {{ category = Unit.Category.{cat} }} end
                  jet.getTypeName = function() return "{airframe}" end
                  wexist = true
                  wpt = {{ x = 1000, y = 2500, z = 2000 }}
                  w = {{ id_ = 77, getPoint = function() return wpt end, getVelocity = function() return {{ x = 10, y = -50, z = 150 }} end,
                        isExist = function() return wexist end, getTypeName = function() return "{weapon}" end,
                        getDesc = function() return {{ category = Weapon.Category.{wcat} }} end }}
                  handler:onEvent({{ id = world.event.S_EVENT_SHOT, initiator = jet, weapon = w }})
                  now = 101; ArmaBridge.tickWeapons(nil, now)
                  wpt = {{ x = 1100, y = 600, z = 2300 }}
                  now = 102; ArmaBridge.tickWeapons(nil, now)
                  wexist = false
                  now = 103; ArmaBridge.tickWeapons(nil, now)
                  handler:onEvent({{ id = world.event.S_EVENT_SHOOTING_START, initiator = jet, weapon_name = "" }})
                  handler:onEvent({{ id = world.event.S_EVENT_SHOOTING_END, initiator = jet, weapon_name = "" }})
                  handler:onEvent({{ id = world.event.S_EVENT_DEAD, initiator = jet }})
                """)
                msgs = [json.loads(x) for x in L.eval("ArmaBridge.drain()").split("\n")]
                self.assertEqual([m["t"] for m in msgs], ["wshot", "wpos", "wpos", "wimp", "gun", "gun", "jetdead"])
                self.assertEqual((msgs[0]["type"], msgs[0]["cat"]), (weapon, wcatname))
                self.assertEqual(msgs[3]["type"], weapon)
                self.assertEqual([(m["on"], m["type"]) for m in msgs[4:6]], [(True, gun), (False, gun)])

    def test_both_aircraft_hit_and_warned(self):
        # Arma hits and missile warnings reach whichever aircraft the player flies
        for cat in ("AIRPLANE", "HELICOPTER"):
            with self.subTest(category=cat):
                L = lua()
                L.execute(f"""
                  jet.getDesc = function() return {{ category = Unit.Category.{cat} }} end
                  booms = {{}}
                  trigger.action.explosion = function(p, pw) booms[#booms+1] = {{ p = p, pw = pw }} end
                  jet.getPosition = function() return {{ p = {{ x = 0, y = 500, z = 0 }}, x = {{ x = 1, y = 0, z = 0 }}, y = {{ x = 0, y = 1, z = 0 }}, z = {{ x = 0, y = 0, z = 1 }} }} end
                  ArmaBridge.cmd({{ t = "hit", off = {{ 2, 0, 0 }}, kind = "bullet", hit = 30 }})
                  ArmaBridge.cmd({{ t = "mwarn", clock = 6 }})
                """)
                self.assertEqual(L.eval("#booms"), 1)
                self.assertEqual(L.eval("booms[1].p.x"), 2)
                self.assertEqual(L.eval("texts[1]"), "MISSILE LAUNCH, 6 O'CLOCK")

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

    def test_hit_on_the_airframe(self):
        L = lua()
        L.execute("""
          booms = {}
          trigger.action.explosion = function(p, pw) booms[#booms+1] = { p = p, pw = pw } end
          -- heading east (DCS z), level: forward = +z, right = -x (south), up = +y
          jet.getPosition = function() return { p = { x = 100, y = 3000, z = 200 },
            x = { x = 0, y = 0, z = 1 }, y = { x = 0, y = 1, z = 0 }, z = { x = -1, y = 0, z = 0 } } end
          ArmaBridge.cmd({ t = "hit", off = { 4, 1, -1 }, kind = "bullet", hit = 12, ind = 0, exp = 0, ammo = "B_762x51_Ball" })
          ArmaBridge.cmd({ t = "hit", off = { -6, 0, 1 }, kind = "missile", hit = 300, ind = 80, exp = 0.8, ammo = "M_Titan_AA" })
          ArmaBridge.cmd({ t = "hit", off = { 0, 0, 0 }, kind = "bullet", hit = 1e9 })
          ArmaBridge.cmd({ t = "mwarn", clock = 4.4, ammo = "M_Titan_AA" })
          ArmaBridge.cmd({ t = "mwarn", clock = 0 })
        """)
        b = lambda i, k: L.eval(f"booms[{i}].{k}")
        # bullet: 4 m forward (east, +z), 1 m right (south, -x), 1 m down
        self.assertEqual((b(1, "p.x"), b(1, "p.y"), b(1, "p.z")), (99, 2999, 204))
        self.assertAlmostEqual(b(1, "pw"), 0.12)
        # missile: 6 m back on the tail boom, sized by its warhead, not its direct-hit number
        self.assertEqual((b(2, "p.x"), b(2, "p.y"), b(2, "p.z")), (100, 3001, 194))
        self.assertAlmostEqual(b(2, "pw"), 1.6)
        self.assertEqual(b(3, "pw"), 20)                      # capped
        self.assertEqual(L.eval("texts[1]"), "MISSILE LAUNCH, 4 O'CLOCK")
        self.assertEqual(L.eval("texts[2]"), "MISSILE LAUNCH, 12 O'CLOCK")

    def test_mirrored_units_move_smoothly(self):
        L = lua()
        L.execute("""
          now = 100
          -- an Arma rifleman at lat 41.01 walking north 1.5 m/s: lead point 2.25 m ahead
          function send(lat, llat) ArmaBridge.cmd({ t = "unit", id = 7, side = "red", kind = "inf_rifle", lat = lat, lon = 44.0, llat = llat, llon = 44.0, hdg = 0 }) end
          send(41.01, 41.01 + 2.25 / 111000)
          g = groups["AB_7"]
        """)
        self.assertEqual(L.eval("#added"), 1)
        self.assertEqual(L.eval("added[1].units[1].type"), "Infantry AK")
        self.assertEqual(L.eval("g.ctrl.options[0]"), 4)            # weapons held
        self.assertEqual(L.eval("g.ctrl.commands[1].id"), "SetImmortal")
        self.assertEqual(L.eval("g.ctrl.commands[2].id"), "SetInvisible")
        # next update: steered, not re-spawned, toward the lead point at the speed that gets it there in 1.5 s
        L.execute("now = 100.5; send(41.01 + 0.75 / 111000, 41.01 + 3.0 / 111000)")
        self.assertEqual(L.eval("#added"), 1)
        self.assertEqual(L.eval("#g.ctrl.tasks"), 1)
        self.assertAlmostEqual(L.eval("g.ctrl.tasks[1].params.route.points[2].x"), 0.01 * 111000 + 3.0, places=3)
        self.assertAlmostEqual(L.eval("g.ctrl.tasks[1].params.route.points[1].speed"), 3.0 / 1.5, places=3)
        self.assertEqual(L.eval("g.ctrl.tasks[1].params.route.points[1].action"), "Off Road")
        # too soon for another route (0.4 s): skipped
        L.execute("now = 100.7; send(41.01 + 1.0 / 111000, 41.01 + 3.3 / 111000)")
        self.assertEqual(L.eval("#g.ctrl.tasks"), 1)
        # it caught up and Arma's man stopped: told to stand still, once
        L.execute("g.unit.pos.x = 0.01 * 111000 + 3.0; now = 102; send(41.01 + 3.0 / 111000, 41.01 + 3.0 / 111000); now = 103; send(41.01 + 3.0 / 111000, 41.01 + 3.0 / 111000)")
        self.assertEqual(L.eval("#g.ctrl.tasks"), 2)
        self.assertEqual(L.eval("g.ctrl.tasks[2].params.route.points[2].speed"), 0)
        # a vehicle can go faster, but no faster than unit_max_veh
        L.execute("ArmaBridge.cmd({ t = 'unit', id = 8, side = 'blue', kind = 'car', lat = 41.0, lon = 44.0 }); now = 110;"
                  "ArmaBridge.cmd({ t = 'unit', id = 8, side = 'blue', kind = 'car', lat = 41.0, lon = 44.0, llat = 41.0 + 70 / 111000, llon = 44.0 })")
        self.assertEqual(L.eval("added[2].units[1].type"), "Hummer")
        self.assertAlmostEqual(L.eval("groups['AB_8'].ctrl.tasks[1].params.route.points[1].speed"), 30, places=3)
        # far off (a DCS house in the way): re-spawned where Arma has it
        L.execute("now = 120; send(41.02, 41.02)")
        self.assertEqual(L.eval("#added"), 3)
        # dead vehicle: smoke and gone; a man just goes
        L.execute("smokes = 0; trigger.action.effectSmokeBig = function() smokes = smokes + 1 end;"
                  "ArmaBridge.cmd({ t = 'unitgone', id = 8, dead = true }); ArmaBridge.cmd({ t = 'unitgone', id = 7, dead = true })")
        self.assertEqual(L.eval("smokes"), 1)
        self.assertIsNone(L.eval("groups['AB_7']"))

    def test_link_watch_and_lag(self):
        L = lua()
        L.execute("""
          ArmaBridge.lastArma = nil
          now = 10; ArmaBridge.cmd({ t = "hb" })                     -- first word from Arma
          now = 20; ArmaBridge.tickLink(nil, 20)                     -- 10 s of silence
          now = 22; ArmaBridge.tickLink(nil, 22)                     -- said once only
          now = 23; ArmaBridge.cmd({ t = "hb" })
          now = 30; ArmaBridge.tickWeapons(nil, 29.93)               -- ran 70 ms late
          env.mission = { theatre = "Caucasus" }
          ArmaBridge.tickMission(nil, 30)
        """)
        self.assertEqual([L.eval(f"texts[{i}]") for i in range(1, L.eval("#texts") + 1)],
                         ["ARMA LINK UP", "ARMA LINK LOST: nothing from Arma for 10 s", "ARMA LINK BACK after 13 s"])
        m = json.loads(L.eval("ArmaBridge.drain()").split("\n")[-1])
        self.assertEqual((m["t"], m["up"]), ("mission", 30))
        self.assertAlmostEqual(m["lag"], 0.07, places=6)
        self.assertEqual(L.eval("ArmaBridge.lagMax"), 0)

    def test_silent_failures_are_logged(self):
        L = lua()
        L.execute("""
          logs = {}
          env.info = function(s) logs[#logs+1] = s end
          -- hook transport with nothing draining the queue: warned once, on screen and in dcs.log
          for i = 1, 2005 do ArmaBridge.emit({ t = "jet" }) end
          -- a message from Arma that can't be decoded
          ArmaBridge.udp_in = { n = 0, receive = function(self) self.n = self.n + 1; if self.n == 1 then return "{not json" end end }
          ArmaBridge.tickIn(nil, 0)
        """)
        logs = [L.eval(f"logs[{i}]") for i in range(1, L.eval("#logs") + 1)]
        self.assertTrue(any("nothing is collecting messages" in x for x in logs), logs)
        self.assertTrue(any("not understood (1 so far)" in x and "{not json" in x for x in logs), logs)
        self.assertTrue(any("piling up" in L.eval(f"texts[{i}]") for i in range(1, L.eval("#texts") + 1)))
        self.assertEqual(L.eval("#ArmaBridge.queue"), 2000)

    def test_decoder(self):
        L = lua()
        m = L.eval("""ArmaBridge.decode('{"t":"laser","id":"A \\\\"B\\\\"","lat":41.5,"lon":-44.25e0,"code":1688,"on":true,"v":[1,2,3],"o":{}}')""")
        self.assertEqual(m["t"], "laser")
        self.assertEqual(m["id"], 'A "B"')
        self.assertEqual(m["lon"], -44.25)
        self.assertEqual(m["code"], 1688)
        self.assertEqual(list(m["v"].values()), [1, 2, 3])

    # ------------------------------------------------------------------ Export.lua, run for BOTH aircraft
    AIRFRAMES = ("A-10C_2", "AH-64D_BLK_II")

    def export(self, name, setup=""):
        """Export.lua loaded in a fake DCS export environment flying `name`. `setup` (Lua) runs
        after the script is loaded, so it can fill in ArmaBridgeExportCfg.PROFILES."""
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute(r"""
          sent = {}; notes = {}; logged = {}
          lfs = { currentdir = function() return "C:/DCS/" end, writedir = function() return "C:/SG/" end }
          io = { open = function(path)
            if path:find("Turret") then logpath = path; return { write = function(self, s) logged[#logged+1] = s end, flush = function() end, close = function() end } end
            return { write = function(self, s) notes[#notes+1] = s end, close = function() end } end }
          os = { date = function() return "D " end }
          package.preload.socket = function() return { udp = function() return {
              settimeout = function() end, sendto = function(self, s) sent[#sent+1] = s; return 1 end, close = function() end } end } end
          t = 10
          name = "%s"
          args = {}; cockpit = {}
          snares = { flare = 30, chaff = 30 }
          LoGetSnares = function() return snares end
          LoGetAircraftDrawArgumentValue = function(i) return args[i] or 0 end
          GetDevice = function(n) return { get_argument_value = function(self, i) return cockpit[i] or 0 end } end
          LoGetVersionInfo = function() return { ProductVersion = { 2, 9, 10, 4160 } } end
          LoGetModelTime = function() return t end
          LoGetPilotName = function() return 'Lt "Ace" Smith' end
          LoGetSelfData = function() return { Name = name, LatLongAlt = { Lat = 41.98, Long = 44.11, Alt = 1500 }, Heading = 1.5, Pitch = -0.1, Bank = 0.2 } end
          LoGetVectorVelocity = function() return { x = 5, y = -2, z = 150 } end
          LoGetMechInfo = function() return { gear = { value = 0 }, flaps = { value = 0.5 } } end
          LoGetAltitudeAboveGroundLevel = function() return 900 end
          prev_called = 0
          LuaExportAfterNextFrame = function() prev_called = prev_called + 1 end
        """ % name)
        with open(os.path.join(ROOT, "Scripts", "ArmaBridgeExport.lua"), encoding="utf-8") as f:
            L.execute(f.read())
        L.execute("P = ArmaBridgeExportCfg.PROFILES[name]; CAL = ArmaBridgeExportCfg.CAL; " + setup)
        L.execute("LuaExportStart(); LuaExportAfterNextFrame()")
        return L

    def msgs(self, L, kind=None):
        out = [json.loads(L.eval(f"sent[{i}]")) for i in range(1, L.eval("#sent") + 1)]
        return [m for m in out if kind is None or m["t"] == kind]

    def test_export_jet_json(self):
        for name in self.AIRFRAMES:
            with self.subTest(airframe=name):
                L = self.export(name)
                L.execute("t = 10.01; LuaExportAfterNextFrame(); t = 10.04; LuaExportAfterNextFrame()")
                self.assertEqual([m["t"] for m in self.msgs(L)], ["hello", "jet", "jet"])   # 10.01 skipped (30 Hz)
                j = self.msgs(L, "jet")[0]
                self.assertEqual(j["vel"], [5, 150, -2])
                self.assertAlmostEqual(j["hdg"], 1.5)
                self.assertEqual(j["flaps"], 0.5)
                for k in ("gaz", "taz", "las"):
                    self.assertNotIn(k, j)                    # nothing calibrated yet: nothing guessed
                self.assertEqual(L.eval("prev_called"), 3)    # chained the previous export function
                h = self.msgs(L, "hello")[0]
                self.assertEqual((h["airframe"], h["dver"], h["cal"]), (name, "2.9.10.4160", "none"))
                self.assertEqual(h["pilot"], 'Lt "Ace" Smith')
                # a nan or inf from DCS must not turn the update into invalid JSON
                L.execute("LoGetVectorVelocity = function() return { x = 0/0, y = 1/0, z = 150 } end; t = 11; LuaExportAfterNextFrame()")
                self.assertEqual(self.msgs(L, "jet")[-1]["vel"], [0, 150, 0])
                # the log says what the script can and can't send for this aircraft
                notes = "".join(L.eval(f"notes[{i}]") for i in range(1, L.eval("#notes") + 1))
                self.assertIn("started: DCS 2.9.10.4160", notes)
                self.assertIn("first update sent", notes)
                self.assertIn("sight NOT calibrated", notes)
                if name.startswith("AH-64"):
                    self.assertIn("turret NOT calibrated", notes)
                else:
                    self.assertNotIn("turret", notes)          # the A-10's gun has no turret

    def test_export_unknown_aircraft(self):
        L = self.export("F-16C_50")
        h = self.msgs(L, "hello")[0]
        self.assertEqual(h["cal"], "none")
        self.assertIn("no profile for F-16C_50", L.eval("notes[2]"))
        self.assertEqual(len(self.msgs(L, "jet")), 1)          # still flies in Arma

    def test_export_turret(self):
        # only the Apache has a turret; the same numbers on the A-10 profile would never be read
        setup = """
          if P.turret then P.turret.az_arg, P.turret.el_arg = 300, 301; P.turret.el = { down = -0.75, centre = 0.25, up = 0.5 } end
          args = { [300] = 0.5, [301] = -0.5, [7] = 0.2 }"""
        L = self.export("A-10C_2", setup)
        self.assertNotIn("gaz", self.msgs(L, "jet")[0])
        L = self.export("AH-64D_BLK_II", setup)
        last = lambda: self.msgs(L, "jet")[-1]
        self.assertAlmostEqual(last()["gaz"], 43.0)               # half way to the right stop (86)
        self.assertAlmostEqual(last()["gel"], -45.0)              # 0.75 of the way from centre (0.25) to down (-0.75 = -60)
        L.execute("args[301] = 0.5; t = 12; LuaExportAfterNextFrame()")
        self.assertAlmostEqual(last()["gel"], 11.0)               # up stop
        L.execute("args[300] = 50; t = 13; LuaExportAfterNextFrame()")
        self.assertEqual(last()["gaz"], 180)                      # a wild value is clamped, the update still goes out
        self.assertEqual(L.eval("#logged"), 0)                    # no calibration log unless asked

    def test_export_calibration_log(self):
        for name in self.AIRFRAMES:
            with self.subTest(airframe=name):
                L = self.export(name, "CAL.calibrate = true; args = { [7] = 0.2 }")
                L.execute("args[7] = 0.9; cockpit[55] = 1; t = 11; LuaExportAfterNextFrame()")
                self.assertTrue(L.eval("logpath").endswith("ArmaBridgeTurret.log"))
                lines = [L.eval(f"logged[{i}]") for i in range(1, L.eval("#logged") + 1)]
                self.assertIn("DCS 2.9.10.4160", lines[0])            # the version to copy into calibrated_for
                self.assertTrue(lines[-1].rstrip().endswith("| 7=0.9000 c55=1.0000"), lines)
                self.assertIn(name, lines[-1])

    def test_export_sight_and_countermeasures(self):
        # both aircraft have a sight (TADS, pod) and countermeasures
        setup = "P.sight.az_arg, P.sight.el_arg, P.sight.laser_arg = 400, 401, 555; args = { [400] = 0.25, [401] = -0.5 }"
        for name in self.AIRFRAMES:
            with self.subTest(airframe=name):
                L = self.export(name, setup)
                j = self.msgs(L, "jet")[-1]
                self.assertNotIn("gaz", j)
                self.assertAlmostEqual(j["taz"], 22.5)                # a quarter of the way to 90 right
                down = 30 if name.startswith("AH-64") else 60
                self.assertAlmostEqual(j["tel"], -down / 2)           # half way to the down reference
                self.assertFalse(j["las"])
                L.execute("cockpit[555] = 1; snares = { flare = 28, chaff = 30 }; t = 11; LuaExportAfterNextFrame()")
                self.assertEqual([(c["flare"], c["chaff"]) for c in self.msgs(L, "cm")], [(2, 0)])
                self.assertTrue(self.msgs(L, "jet")[-1]["las"])        # trigger pulled
                L.execute("snares = { flare = 60, chaff = 30 }; t = 12; LuaExportAfterNextFrame()")
                self.assertEqual(len(self.msgs(L, "cm")), 1)            # a rearm sends nothing

    def test_export_calibration_state(self):
        sight = "P.sight.az_arg, P.sight.el_arg = 300, 301; args = { [300] = 0.2, [301] = 0.1 }"
        for name in self.AIRFRAMES:
            with self.subTest(airframe=name):
                cal = lambda extra="": self.msgs(self.export(name, sight + extra), "hello")[-1]["cal"]
                self.assertEqual(cal(), "unchecked")
                self.assertEqual(cal('; P.calibrated_for = "2.9.10.4160"'), "ok")
                self.assertEqual(cal('; P.calibrated_for = "2.9.9.1000"'), "stale")      # DCS updated since
                L = self.export(name, sight + '; P.calibrated_for = "2.9.10.4160"')
                L.execute("args[300] = 5; for i = 1, 40 do t = 10 + i * 0.04; LuaExportAfterNextFrame() end; t = 12; LuaExportAfterNextFrame()")
                self.assertEqual(self.msgs(L, "hello")[-1]["cal"], "suspect")
                notes = "".join(L.eval(f"notes[{i}]") for i in range(1, L.eval("#notes") + 1))
                self.assertIn("out of the calibrated range", notes)

    def test_export_send_errors_logged(self):
        L = self.export("A-10C_2")
        L.execute("""
          local u = package.preload.socket().udp()
          sendfail = 0
          ArmaBridgeExportCfg = ArmaBridgeExportCfg   -- (keeps the table alive)
        """)
        # make the socket fail: the first failure and every 1000th are logged with the reason
        L.execute("""
          package.loaded.socket = nil
          package.preload.socket = function() return { udp = function() return {
            settimeout = function() end, sendto = function() return nil, "host unreachable" end, close = function() end } end } end
          LuaExportStart(); t = 20; LuaExportAfterNextFrame()
        """)
        notes = "".join(L.eval(f"notes[{i}]") for i in range(1, L.eval("#notes") + 1))
        self.assertIn("host unreachable", notes)
        self.assertIn("wrong HOST", notes)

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



class ServerTelemetry(unittest.TestCase):
    def setup(self, extra=""):
        L = lua()
        L.execute("""
          function pmat(f, u, r) return { x = f, y = u, z = r, p = { x = 1000, y = 3500, z = 2000 } } end
          function air(name, typ, id, pos)
            local u = mkunit(name)
            u.getTypeName = function() return typ end
            u.getID = function() return id end
            u.getPlayerName = function() return name end
            u.getPosition = function() return pos end
            u.getPoint = function() return { x = 1000, y = 3500, z = 2000 } end
            u.getVelocity = function() return { x = 100, y = -5, z = 50 } end
            u.getDrawArgumentValue = function(_, a) return 0 end
            return u
          end
          -- level, nose north; right-wing-down 30 deg
          lead = air("HAWG 11", "A-10C_2", 1, pmat({x=1,y=0,z=0}, {x=0,y=1,z=0}, {x=0,y=0,z=1}))
          wing = air("HAWG 12", "A-10C_2", 2, pmat({x=0,y=0,z=1}, {x=0,y=math.cos(math.rad(30)),z=0}, {x=0,y=-math.sin(math.rad(30)),z=math.cos(math.rad(30))}))
          heli = air("OUTLAW 41", "OH58D", 3, pmat({x=1,y=0,z=0}, {x=0,y=1,z=0}, {x=0,y=0,z=1}))
          heli.getDesc = function() return { category = 1 } end
          coalition.getPlayers = function() return { lead, wing, heli } end
        """ + extra)
        return L

    def msgs(self, L):
        out = L.eval("ArmaBridge.drain()")
        return [json.loads(x) for x in out.split("\n") if x] if out else []

    def test_off_by_default(self):
        L = self.setup()
        L.execute("ArmaBridge.drain(); ArmaBridge.tickTelemetry(nil, 1)")
        self.assertEqual([m["t"] for m in self.msgs(L)], [])

    def test_lead_jet_and_hello(self):
        L = self.setup("ArmaBridge.cfg.server_telemetry = true")
        L.execute("ArmaBridge.drain(); ArmaBridge.tickTelemetry(nil, 1); ArmaBridge.tickTelemetry(nil, 1.05)")
        ms = self.msgs(L)
        self.assertEqual([m["t"] for m in ms], ["hello", "jet", "jet"], "hello once, then jets")
        self.assertEqual(ms[0]["pilot"], "HAWG 11")
        self.assertEqual(ms[0]["airframe"], "A-10C_2")
        j = ms[1]
        self.assertAlmostEqual(j["hdg"], 0, places=6)
        self.assertAlmostEqual(j["bank"], 0, places=6)
        self.assertEqual(j["vel"], [100, 50, -5], "north, east, up")
        self.assertAlmostEqual(j["agl"], 3000, places=3)
        self.assertIn("alt", j)
        self.assertEqual(j["gear"], 0)

    def test_attitude_signs(self):
        L = self.setup()
        # nose east, right wing down 30 deg
        h, p, b = L.eval("ArmaBridge.attitude(wing.getPosition())")
        self.assertAlmostEqual(math.degrees(h), 90, places=4)
        self.assertAlmostEqual(math.degrees(p), 0, places=4)
        self.assertAlmostEqual(math.degrees(b), 30, places=4)

    def test_other_aircraft_as_air(self):
        L = self.setup()
        L.execute("ArmaBridge.drain(); ArmaBridge.tickAir(nil, 1)")
        ms = self.msgs(L)
        self.assertEqual([(m["t"], m["cs"], m["uid"]) for m in ms], [("air", "HAWG 12", 2), ("air", "OUTLAW 41", 3)], "everyone but the lead")
        self.assertEqual(ms[1]["af"], "OH58D")

if __name__ == "__main__":
    unittest.main()
