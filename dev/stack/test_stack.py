"""The whole stack offline, chained over real UDP: DCS's export and mission scripts (in Lua, against
a fake DCS) -> the DLL's network code (extension/examples/stack_harness, the same Bridge the DLL
runs) -> Arma's handler contract, and back: Arma's real JSON encoder (bridge_fnc_send, in SQF-VM)
-> the DLL -> the mission script's commands -> what DCS would do.

    python3 -m unittest dev/stack/test_stack.py          (from the repo root)

Needs: cargo, lupa, SQF-VM ($SQFVM or dev/build_sqfvm.sh). What can't run here is the game itself:
Arma's engine commands (positions, vehicles, sounds) and DCS's real API. Everything the parts say to
each other does run, for real, for both aircraft.
"""
import json
import os
import queue
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "dcs", "tests"))
try:
    import lupa
    import test_lua
except ImportError:
    lupa = None
VM = os.environ.get("SQFVM") or shutil.which("sqfvm")
CARGO = shutil.which("cargo")

# what the Arma handler (bridge_init.sqf, ExtensionCallback) reads from each array: (fewest fields,
# types of the fields it takes with params / select). "n" number, "s" string, "b" bool, "a" array.
ARMA_READS = {
    "hello": (6, "ssssss"),
    "jet": (12, "nnnnnnnannnn"),          # [seq, x, y, agl, hdg, pitch, bank, [vel], ts, gear, flaps, ab]
    "wshot": (9, "nssnnnssb"),
    "wpos": (5, "nnnna"),
    "wimp": (8, "nssnnnsb"),
    "gun": (4, "bssb"),
    "jetdead": (1, "s"),
    "cm": (2, "nn"),
    "mission": (3, "snn"),
    "bldg": (0, ""),
}


def free_port():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class Udp:
    """luasocket's udp(), as far as the DCS scripts use it, on real sockets."""
    def __init__(self):
        self.socks = {}

    def new(self):
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.setblocking(False)
        k = len(self.socks) + 1
        self.socks[k] = s
        return k

    def bind(self, k, port):
        try:
            self.socks[k].bind(("127.0.0.1", int(port)))
            return 1
        except OSError:
            return None

    def send(self, k, data, host, port):
        return self.socks[k].sendto(data.encode() if isinstance(data, str) else data, (host if host != "*" else "127.0.0.1", int(port)))

    def recv(self, k):
        try:
            return self.socks[k].recv(65536).decode()
        except (BlockingIOError, OSError):
            return None

    def close(self, k):
        self.socks[k].close()

    def lua_module(self, L):
        g = L.globals()
        g.py_udp, g.py_bind, g.py_send, g.py_recv, g.py_close = self.new, self.bind, self.send, self.recv, self.close
        L.execute("""
          package.preload.socket = function() return { udp = function()
            local k = py_udp()
            return { settimeout = function() end,
                     setsockname = function(self, h, p) return py_bind(k, p) end,
                     sendto = function(self, s, h, p) return py_send(k, s, h, p) end,
                     receive = function(self) return py_recv(k) end,
                     close = function(self) py_close(k) end } end } end
          require = function(n) local f = package.preload[n]; if f then return f() end; error("no module " .. n) end
        """)


class Harness:
    """The DLL's Bridge outside Arma: what Arma would receive comes out as DLV lines."""
    def __init__(self, listen, dcs_port):
        exe = os.path.join(ROOT, "extension", "target", "debug", "examples", "stack_harness")
        subprocess.run([CARGO, "build", "-q", "--example", "stack_harness"], cwd=os.path.join(ROOT, "extension"), check=True)
        self.p = subprocess.Popen([exe, str(listen), f"127.0.0.1:{dcs_port}", os.path.join(ROOT, "config")],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        self.dlv, self.replies = queue.Queue(), queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()
        assert self.replies.get(timeout=20).startswith("READY")

    def _read(self):
        for line in self.p.stdout:
            line = line.rstrip("\n")
            (self.dlv if line.startswith("DLV ") else self.replies).put(line)

    def ask(self, cmd):
        self.p.stdin.write(cmd + "\n")
        self.p.stdin.flush()
        return self.replies.get(timeout=10)

    def delivered(self, wait=0.4):
        time.sleep(wait)
        out = []
        while not self.dlv.empty():
            f, d = self.dlv.get()[4:].split("\t", 1)
            out.append((f, d))
        return out

    def close(self):
        try:
            self.ask("quit")
        except (OSError, queue.Empty):   # already gone: the kill below is all that's left
            pass
        self.p.kill()


def sqf_parse(arrays):
    """Each SQF data string through SQF-VM's parseSimpleArray, back as Python (types kept)."""
    # SQF-VM has no parseSimpleArray; for literal data (all the DLL ever makes: core/tests/fuzz.rs)
    # compiling it gives the same values
    body = "\n".join(f"diag_log (\"R\" + (str ((call compile {sqf_str(d)}) apply {{ [typeName _x] }})));" for d in arrays)
    with tempfile.TemporaryDirectory() as tmp:
        p = os.path.join(tmp, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    rows = re.findall(r"\[DIAG_LOG\] R(.*)", r.stdout + r.stderr)
    assert len(rows) == len(arrays), (r.stdout + r.stderr)[-2000:]
    return [re.findall(r'"(\w+)"', row) for row in rows]


def sqf_str(s):
    return '"' + s.replace('"', '""') + '"'


def arma_encode(hashes):
    """Arma's own bridge_fnc_send encoder (from bridge_init.sqf) on SQF hashmaps: the JSON it would send."""
    src = open(os.path.join(ROOT, "arma", "bridge", "bridge_init.sqf"), encoding="utf-8").read()
    a = src.index("    bridge_fnc_jsonStr = {")
    b = src.index("        private _res = (\"bridge\" callExtension [\"send\", [_json]]) select 0;", a)
    enc = src[a:b] + '        diag_log ("J" + _json);\n    };\n'
    # SQF-VM can't forEach a hashmap (Arma gives _x = key, _y = value): the same loop over its keys
    enc = enc.replace("} forEach _hash;", "} forEach (keys _hash);").replace(
        "{ _pairs pushBack format", "{ private _y = _hash get _x; _pairs pushBack format")
    assert "forEach (keys _hash)" in enc and "private _y = _hash get _x" in enc, "bridge_fnc_send changed: update this test"
    body = enc + "\n".join(f"[createHashMapFromArray {h}] call bridge_fnc_send;" for h in hashes)
    with tempfile.TemporaryDirectory() as tmp:
        p = os.path.join(tmp, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    rows = re.findall(r"\[DIAG_LOG\] J(.*)", r.stdout + r.stderr)
    assert len(rows) == len(hashes), (r.stdout + r.stderr)[-2000:]
    return rows


# every message Arma sends, keyed like its call site in bridge_init.sqf (dev/audit/contract.py
# checks those keys against the code), with values of the kind the game produces
ARMA_SENDS = {
    "laser": '[["t", "laser"], ["id", "SABER 11"], ["x", XX], ["y", YY], ["h", 1.5], ["code", 1688]]',
    "laseroff": '[["t", "laseroff"], ["id", "SABER 11"]]',
    "ir": '[["t", "ir"], ["id", "SABER 12"], ["x", XX], ["y", YY], ["h", 1.2]]',
    "iroff": '[["t", "iroff"], ["id", "SABER 12"]]',
    "strobe": '[["t", "strobe"], ["id", "SABER 11"], ["x", XX], ["y", YY], ["mode", "flash"]]',
    "strobeoff": '[["t", "strobeoff"], ["id", "SABER 11"]]',
    "smoke": '[["t", "smoke"], ["x", XX], ["y", YY], ["color", "red"]]',
    "hit": '[["t", "hit"], ["off", [1.2, -0.5, 0.3]], ["kind", "bullet"], ["ammo", "B_762x51_Ball"], ["hit", 11], ["ind", 0], ["rng", 0], ["exp", 0]]',
    "mwarn": '[["t", "mwarn"], ["clock", 4], ["ammo", "M_Titan_AA"]]',
    "static": '[["t", "static"], ["id", 7], ["kind", "bldg_small"], ["x", XX], ["y", YY], ["hdg", 45], ["len", 12], ["wid", 8], ["hgt", 6]]',
    "unit": '[["t", "unit"], ["id", "u12"], ["side", "red"], ["kind", "inf_rifle"], ["x", XX], ["y", YY], ["lx", XX + 3], ["ly", YY + 4], ["hdg", 90]]',
    "unitgone": '[["t", "unitgone"], ["id", "u12"], ["dead", true]]',
    "notice": '[["t", "notice"], ["text", "RTB, ""Anvil"" says"]]',    # SQF doubles quotes in a string
    "hb": '[["t", "hb"]]',
}


@unittest.skipUnless(lupa and VM and CARGO, "needs lupa, SQF-VM and cargo")
class Stack(unittest.TestCase):
    def setUp(self):
        self.udp = Udp()
        self.addCleanup(lambda: [s.close() for s in self.udp.socks.values()])
        self.fresh()

    def fresh(self):
        """A new DLL (as a new Arma session) on new ports."""
        self.arma_port, self.dcs_port = free_port(), free_port()
        self.h = Harness(self.arma_port, self.dcs_port)
        self.addCleanup(self.h.close)

    # ------------------------------------------------------------------ DCS side
    def mission(self):
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute(test_lua.STUB)
        self.udp.lua_module(L)
        L.execute("""
          statics = {}; sounds = {}; booms = {}
          coalition.addStaticObject = function(c, s) statics[#statics + 1] = s end
          trigger.action.outSoundForCoalition = function(s, f) sounds[#sounds + 1] = f end
          trigger.action.explosion = function(p, pw) booms[#booms + 1] = { p = p, pw = pw } end
          trigger.action.effectSmokeBig = function() end
          trigger.action.illuminationBomb = function() end
          env.mission = { theatre = "Caucasus" }
          Object = { Category = { UNIT = 1, WEAPON = 2, STATIC = 3, BASE = 4, SCENERY = 5, CARGO = 6 } }
          world.VolumeType = { SEGMENT = 0, BOX = 1, SPHERE = 2, PYRAMID = 3 }
          -- DCS's own buildings near the aircraft: two, each found once
          world.searchObjects = function(cat, vol, cb)
            -- only the wide scan finds them: an Arma building's own spot is empty in DCS, so it gets placed
            if vol.params.radius < 200 then return end
            for i = 1, 2 do
              cb({ getName = function() return "bldg" .. i end, getPoint = function() return { x = 100 * i, y = 510, z = 50 * i } end,
                   getDesc = function() return { box = { min = { y = 0 }, max = { y = 9 } } } end, isExist = function() return true end })
            end
          end
          jet.getPosition = function() return { p = { x = 0, y = 3000, z = 0 }, x = { x = 1, y = 0, z = 0 }, y = { x = 0, y = 1, z = 0 }, z = { x = 0, y = 0, z = 1 } } end
        """)
        src = open(os.path.join(ROOT, "dcs", "bridge_ms.lua"), encoding="utf-8").read()
        src = src.replace("port_out = 49500", f"port_out = {self.arma_port}", 1).replace("port_in = 49501", f"port_in = {self.dcs_port}", 1)
        L.execute(src)
        L.execute("""
          got = {}
          local real = ArmaBridge.cmd
          ArmaBridge.cmd = function(m) got[#got + 1] = m; return real(m) end
          function pump(t)
            now = t
            for _, s in ipairs(sched) do
              if s.t and s.t <= now then s.t = s.f(nil, now) end
            end
          end
        """)
        self.assertEqual(L.eval("ArmaBridge.mode"), "direct", "the mission script didn't find its socket")
        return L

    def export(self, airframe, setup=""):
        L = lupa.LuaRuntime(unpack_returned_tuples=True)
        L.execute(r"""
          notes = {}; logged = {}
          lfs = { currentdir = function() return "C:/DCS/" end, writedir = function() return "C:/SG/" end }
          io = { open = function(path) return { write = function(self, s) notes[#notes + 1] = s end, flush = function() end, close = function() end } end }
          os = { date = function() return "D " end }
          t = 10; lat, lon = 41.98, 44.11
          args = {}; cockpit = {}
          snares = { flare = 30, chaff = 30 }
          LoGetSnares = function() return snares end
          LoGetAircraftDrawArgumentValue = function(i) return args[i] or 0 end
          GetDevice = function(n) return { get_argument_value = function(self, i) return cockpit[i] or 0 end } end
          LoGetVersionInfo = function() return { ProductVersion = { 2, 9, 10, 4160 } } end
          LoGetModelTime = function() return t end
          LoGetPilotName = function() return 'Charles "Hog" L' end
          LoGetSelfData = function() return { Name = AIRFRAME, LatLongAlt = { Lat = lat, Long = lon, Alt = 1500 }, Heading = 1.5, Pitch = -0.1, Bank = 0.2 } end
          LoGetVectorVelocity = function() return { x = 5, y = -2, z = 150 } end
          LoGetMechInfo = function() return { gear = { value = 0 }, flaps = { value = 0.5 } } end
          LoGetAltitudeAboveGroundLevel = function() return 900 end
        """.replace("AIRFRAME", json.dumps(airframe)))
        self.udp.lua_module(L)
        src = open(os.path.join(ROOT, "dcs", "Scripts", "ArmaBridgeExport.lua"), encoding="utf-8").read()
        src = src.replace('local HOST, PORT, RATE = "127.0.0.1", 49500, 1 / 30', f'local HOST, PORT, RATE = "127.0.0.1", {self.arma_port}, 1 / 30', 1)
        L.execute(src)
        L.execute(setup)
        L.execute("LuaExportStart()")
        return L

    # ------------------------------------------------------------------ checks
    def check_arma_contract(self, dlv):
        """Every array Arma gets parses in SQF and has the fields, in the types, its handler reads."""
        kinds = [f for f, _ in dlv]
        types = sqf_parse([d for _, d in dlv])
        for (f, d), ty in zip(dlv, types):
            self.assertIn(f, ARMA_READS, f"Arma has no handler for '{f}'")
            n, want = ARMA_READS[f]
            self.assertGreaterEqual(len(ty), n, f"{f}: {len(ty)} fields, handler reads {n}: {d}")
            short = {"SCALAR": "n", "STRING": "s", "BOOL": "b", "ARRAY": "a"}
            got = "".join(short.get(x, "?") for x in ty[:len(want)])
            self.assertEqual(got, want, f"{f}: field types {got}, handler expects {want}: {d}")
        return kinds

    def sortie(self, airframe, weapon, wcat, cat, setup=""):
        M = self.mission()
        E = self.export(airframe, setup)
        M.execute(f"""
          jet.getDesc = function() return {{ category = Unit.Category.{cat} }} end
          jet.getTypeName = function() return "{airframe}" end
        """)
        # 2 s of flight at 90 fps (the export sends at 30 Hz), a countermeasure release, the mission loops
        for i in range(180):
            E.execute(f"t = {10 + i / 90!r}; lat = lat + 0.000007; LuaExportAfterNextFrame()")
            if i == 90:
                E.execute("snares = { flare = 28, chaff = 29 }")
            if i % 30 == 0:
                M.execute(f"pump({100 + i / 90!r})")
        # a weapon: launched, tracked, impact; the gun; shot down
        M.execute(f"""
          wexist = true
          wpt = {{ x = 1000, y = 2500, z = 2000 }}
          w = {{ id_ = 77, getPoint = function() return wpt end, getVelocity = function() return {{ x = 10, y = -50, z = 150 }} end,
                isExist = function() return wexist end, getTypeName = function() return "{weapon}" end,
                getDesc = function() return {{ category = Weapon.Category.{wcat} }} end }}
          handler:onEvent({{ id = world.event.S_EVENT_SHOT, initiator = jet, weapon = w }})
          pump(103); wpt = {{ x = 1100, y = 600, z = 2300 }}; pump(104); wexist = false; pump(105)
          handler:onEvent({{ id = world.event.S_EVENT_SHOOTING_START, initiator = jet, weapon_name = "" }})
          handler:onEvent({{ id = world.event.S_EVENT_SHOOTING_END, initiator = jet, weapon_name = "" }})
          pump(125); pump(130)   -- the buildings loop runs every 20 s
        """)
        dlv = self.h.delivered()
        return M, E, dlv

    # ------------------------------------------------------------------ the tests
    def test_both_aircraft_dcs_to_arma(self):
        cases = [
            ("A-10C_2", "GBU_12", "BOMB", "AIRPLANE", ""),
            ("AH-64D_BLK_II", "AGM_114K", "MISSILE", "HELICOPTER",
             # a calibrated turret and sight, so the Apache's extra fields go through the chain too
             ("local P = ArmaBridgeExportCfg.PROFILES['AH-64D_BLK_II']; P.calibrated_for = '2.9.10.4160'; "
              "P.turret.az_arg, P.turret.el_arg = 90, 91; args[90], args[91] = 0.25, -0.1; "
              "P.sight.az_arg, P.sight.el_arg, P.sight.laser_arg = 92, 93, 94; args[92], args[93], args[94] = 0.1, -0.2, 1")),
        ]
        for n, (airframe, weapon, wcat, cat, setup) in enumerate(cases):
            with self.subTest(airframe=airframe):
                if n:
                    self.fresh()
                M, _E, dlv = self.sortie(airframe, weapon, wcat, cat, setup)
                kinds = self.check_arma_contract(dlv)
                for k in ("hello", "mission", "jet", "cm", "wshot", "wpos", "wimp", "gun", "bldg"):
                    self.assertIn(k, kinds, f"{airframe}: no {k} reached Arma")
                self.assertGreaterEqual(kinds.count("jet"), 55, "jet updates lost on the way")
                hello = next(d for f, d in dlv if f == "hello")
                self.assertIn(airframe, hello)
                self.assertIn('Charles ""Hog"" L', hello)            # the quoted callsign survived as SQF
                wshot = next(d for f, d in dlv if f == "wshot")
                self.assertIn(weapon, wshot)
                stats = self.h.ask("stats")
                self.assertTrue(stats.startswith("STATS [") and ",0,0," in stats, stats)
                st = [int(x) for x in stats[7:-1].split(",")]
                self.assertEqual(st[1], 0, f"the DLL refused DCS messages: {stats}")
                if airframe.startswith("AH-64"):
                    jet = [d for f, d in dlv if f == "jet"][-1]
                    self.assertEqual(len(re.findall(r"\[", jet)), 4, f"no turret / sight in the Apache's jet array: {jet}")
                self.assertEqual([x for x in M.eval("table.concat(log_lines, '\\n')").split("\n") if "failed" in x], [])
                self.h.delivered(0.1)

    def test_every_arma_message_reaches_dcs(self):
        M = self.mission()
        E = self.export("A-10C_2")
        for i in range(9):
            E.execute(f"t = {10 + i / 90!r}; LuaExportAfterNextFrame()")
        jet = [d for f, d in self.h.delivered() if f == "jet"][-1]
        ax, ay = json.loads(jet.replace('""', '"'))[1:3]      # where Arma puts the aircraft
        hashes = [v.replace("XX", f"{ax}").replace("YY", f"{ay}") for v in ARMA_SENDS.values()]
        jsons = arma_encode(hashes)
        for t, j in zip(ARMA_SENDS, jsons):
            json.loads(j)                                       # Arma's encoder makes valid JSON
            self.assertEqual(self.h.ask("send " + j), "SENT ok", f"the DLL refused Arma's {t}: {j}")
        time.sleep(0.3)
        M.execute("pump(200); pump(201)")
        got = {M.eval(f"got[{i}].t"): i for i in range(1, M.eval("#got") + 1)}
        self.assertEqual(set(got), set(ARMA_SENDS), "messages lost between Arma and DCS")
        logs = M.eval("table.concat(log_lines, '\\n')").split("\n")
        self.assertEqual([x for x in logs if "failed" in x or "refused" in x], [], "a DCS command failed")
        # what DCS did with them
        self.assertGreaterEqual(M.eval("#spots"), 2)                      # laser and IR
        self.assertEqual(M.eval("spots[1].code"), 1688)
        self.assertEqual(M.eval("smoked"), 1, "red smoke didn't come out red (DCS: green 0, red 1)")
        # the switch-offs found what they switch off
        self.assertFalse(M.eval("spots[1].alive"), "laseroff left the laser on")
        self.assertFalse(M.eval("spots[2].alive"), "iroff left the IR pointer on")
        self.assertTrue(M.eval("spots[1].code == 1688 and spots[2].ir"))
        self.assertGreaterEqual(M.eval("#destroyed"), 1, "unitgone left the unit in DCS")
        self.assertEqual(M.eval("ArmaBridge.lastArma"), 200, "Arma's messages (all in at 200) didn't count as the link being up")
        # Arma's hit lands at the offset on the aircraft: 1.2 m ahead, 0.5 m left, 0.3 m up (jet at 0, 3000, 0)
        bp = M.eval("booms[1].p")
        self.assertAlmostEqual(bp.x, 1.2, places=3); self.assertAlmostEqual(bp.y, 3000.3, places=3); self.assertAlmostEqual(bp.z, -0.5, places=3)
        self.assertGreaterEqual(M.eval("#statics"), 1)
        self.assertGreaterEqual(M.eval("#added"), 1)                      # the unit
        self.assertGreaterEqual(M.eval("#booms"), 1)                      # the hit
        texts = [M.eval(f"texts[{i}]") for i in range(1, M.eval("#texts") + 1)]
        self.assertTrue(any("O'CLOCK" in t for t in texts), texts)
        self.assertTrue(any('"Anvil"' in t for t in texts), texts)        # the notice, quotes intact
        # round trip: Arma put the jet at (ax, ay); a laser there comes back to DCS at the jet's lat/lon
        lat, lon = M.eval(f"got[{got['laser']}].lat"), M.eval(f"got[{got['laser']}].lon")
        self.assertAlmostEqual(lat, E.eval("lat"), delta=1e-5)            # about 1 m
        self.assertAlmostEqual(lon, E.eval("lon"), delta=1e-5)
        llat = M.eval(f"got[{got['unit']}].llat")
        self.assertGreater(llat, lat)                                     # the lead point is north of the unit (+4 m)

    def test_dcs_restart_and_garbage_on_the_wire(self):
        self.mission()
        E = self.export("A-10C_2")
        for i in range(90):
            E.execute(f"t = {10 + i / 90!r}; LuaExportAfterNextFrame()")
        before = [f for f, _ in self.h.delivered()].count("jet")
        # DCS mission restart: loading takes seconds, then a fresh export (new socket, seq and time back
        # near 0) must come through at once, not be held as a second seat or dropped as stale
        time.sleep(2.2)
        E2 = self.export("A-10C_2")
        for i in range(30):
            E2.execute(f"t = {0.1 + i / 90!r}; LuaExportAfterNextFrame()")
        after = [f for f, _ in self.h.delivered()].count("jet")
        self.assertGreaterEqual(before, 28)
        self.assertGreaterEqual(after, 8, "updates after a DCS restart were dropped as stale")
        # junk at the DLL's port is counted, nothing reaches Arma
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        for junk in (b"", b"{", b'{"t":"jet"}', b"\xff\xfe", b'{"t":"nope","seq":1,"ts":1}'):
            s.sendto(junk, ("127.0.0.1", self.arma_port))
        s.close()
        self.assertEqual(self.h.delivered(), [])
        st = [int(x) for x in self.h.ask("stats")[7:-1].split(",")]
        self.assertGreaterEqual(st[1], 4, st)



def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


class CasHarness(Harness):
    """The DLL's AI-pilot link outside Arma."""
    def __init__(self, listen, voice_port):
        exe = os.path.join(ROOT, "extension", "target", "debug", "examples", "cas_harness")
        subprocess.run([CARGO, "build", "-q", "--example", "cas_harness"], cwd=os.path.join(ROOT, "extension"), check=True)
        self.p = subprocess.Popen([exe, str(listen), str(voice_port)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        self.dlv, self.replies = queue.Queue(), queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()
        assert self.replies.get(timeout=20).startswith("READY")


def sqf_pairs(arrays):
    """SQF pairs arrays ([[key, value], ...]) as Python dicts {key: (typeName, value as text)}."""
    body = "\n".join(f'diag_log ("R" + str ((call compile {sqf_str(d)}) apply {{ [_x select 0, typeName (_x select 1)] }}));' for d in arrays)
    with tempfile.TemporaryDirectory() as tmp:
        p = os.path.join(tmp, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    rows = re.findall(r"\[DIAG_LOG\] R(.*)", r.stdout + r.stderr)
    assert len(rows) == len(arrays), (r.stdout + r.stderr)[-2000:]
    return [dict(re.findall(r'\["([\w.]+)","(\w+)"\]', row)) for row in rows]


def arma_events(fn, src_file, events):
    """Arma's own event encoder (aicas_fnc_send / isr_fnc_send) on [ev, [[k, v]...]]: the JSON it sends."""
    src = read(os.path.join(ROOT, "arma", "ai_cas", src_file))
    js = "aicas_fnc_jsonStr" if fn == "aicas_fnc_send" else "isr_fnc_jsonStr"
    a = src.index(js + " = {"); jstr = src[a:src.index("};", a) + 2]
    a = src.index(fn + " = {"); send = src[a:src.index("\n};", a) + 3]
    send = re.sub(r'(private _r = )?"bridge" callExtension \["cas_send", \[(.*)\]\];', r'diag_log ("J" + (\2));', send)
    send = re.sub(r'if \(\(_r select 0\) != "ok"\).*\n', "", send)
    send = re.sub(r'\n\s*(\["EVENT"|diag_log text).*\n', "\n", send)
    body = "aicas_fnc_sig = { 0.8 };\n" + jstr + "\n" + send + "\n" + "\n".join(f"[{json.dumps(ev)}, {kv}] call {fn};" for ev, kv in events)
    with tempfile.TemporaryDirectory() as tmp:
        p = os.path.join(tmp, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    rows = re.findall(r"\[DIAG_LOG\] J(.*)", r.stdout + r.stderr)
    assert len(rows) == len(events), (r.stdout + r.stderr)[-2000:]
    return rows


def arma_cases(src_file, start):
    s = read(os.path.join(ROOT, "arma", "ai_cas", src_file))
    a = s.index(start)
    return set(re.findall(r'case "(\w+)"', s[a:s.index("\n};", a)]))


@unittest.skipUnless(lupa and VM and CARGO, "needs lupa, SQF-VM and cargo")
class VoiceLink(unittest.TestCase):
    """voice service -> DLL (cas link) -> Arma's AI pilot and drone, and back."""
    def setUp(self):
        sys.path.insert(0, os.path.join(ROOT, "voice"))
        import brain
        import isr
        self.brain, self.isr = brain, isr
        self.port = free_port()
        self.voice = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.voice.bind(("127.0.0.1", 0))
        self.voice.settimeout(2)
        self.addCleanup(self.voice.close)
        self.h = CasHarness(self.port, self.voice.getsockname()[1])
        self.addCleanup(self.h.close)
        self.out = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.addCleanup(self.out.close)

    def to_arma(self, msgs):
        for m in msgs:
            self.out.sendto(json.dumps(m).encode(), ("127.0.0.1", self.port))   # as voice/service.py does
        return self.h.delivered()

    def test_what_the_voice_says_arma_understands(self):
        p = self.brain.Pilot("Hog 11", "Anvil", 0, coaching=0, variety=False)
        sends = [m for a, m in p.event("station", {"until": "1420"}) if a == "send"]   # as the service: Arma's clock checks him in
        for call in [("Hog 11, Anvil, nine-line follows, IP Alpha, heading 270, offset left, 6.2, 2100 feet, "
                      "truck in the open, grid 38T LM 123 456, laser 1688, friendlies south 800, egress north, ordnance guns"),
                     "readback correct"]:
            sends += [m for a, m in p.hear(call) if a == "send"]
        p.event("in", {})
        for call in ["cleared hot", "abort abort abort", "continue dry", "hold", "rtb"]:
            sends += [m for a, m in p.hear(call) if a == "send"]
        for words in ["launch", "orbit grid 38T LM 123 456, 800 meters, angels 5", "eyes on grid 38T LM 123 456",
                      "track", "sparkle", "snake", "stop", "bda", "rtb"]:
            t, _ = self.isr.parse(words)
            self.assertIsNotNone(t, words)
            sends.append(t)
        kinds = {m["t"] for m in sends}
        self.assertTrue({"cas_task", "cas_cmd", "isr_task"} <= kinds, kinds)
        dlv = self.to_arma(sends)
        self.assertEqual(len(dlv), len(sends), "the DLL dropped some of the voice's messages")
        pairs = sqf_pairs([d for _, d in dlv])
        cas_cmds = arma_cases("ai_cas_init.sqf", 'case "cas_cmd": {')
        isr_cmds = arma_cases("ai_cas_isr.sqf", "isr_fnc_onTask = {")
        for (f, _), m, kv in zip(dlv, sends, pairs):
            self.assertEqual(f, m["t"])
            if f == "cas_cmd":
                self.assertIn(m["cmd"], cas_cmds, f"Arma's pilot has no case for cmd {m['cmd']}")
            if f == "isr_task":
                self.assertIn(m["cmd"], isr_cmds, f"Arma's drone has no case for cmd {m['cmd']}")
            if f == "cas_task":
                # the fields Arma's attack reads, there and in the type it expects
                for k, ty in [("hdg", "SCALAR"), ("dist_nm", "SCALAR"), ("grid.digits", "STRING"), ("mark.type", "STRING"),
                              ("mark.code", "SCALAR"), ("egress", "STRING"), ("ord", "STRING"), ("ip.name", "STRING")]:
                    self.assertEqual(kv.get(k), ty, f"cas_task {k}: {kv}")
            if m.get("cmd") == "orbit":
                self.assertEqual((kv.get("radius"), kv.get("alt"), kv.get("grid.digits")), ("SCALAR", "SCALAR", "STRING"), kv)

    def test_what_arma_says_the_voice_understands(self):
        src = "\n".join(read(os.path.join(ROOT, "arma", "ai_cas", f)) for f in ("ai_cas_init.sqf", "ai_cas_isr.sqf"))
        sample = {"why": '"no CAS weapons unlocked yet"', "what": '"truck"', "model": '"Greyhawk"', "kind": '"lgb"', "from": '"south"',
                  "reason": '"lost"', "color": '"red"', "class": '"O_Truck_02_F"', "cmd": '"orbit"', "until": '"14:20"', "now": '"14:00"',
                  "where": '"north"', "grid": '"123456"', "bear": "135", "desc": '"two trucks"'}
        def events(fn):
            out = []
            for m in re.finditer(r'\[\s*"(\w+)"\s*,\s*\[(\[.*?\])\]\s*\]\s*call ' + fn, src):
                keys = re.findall(r'\[\s*"(\w+)"\s*,', m.group(2))
                out.append((m.group(1), "[" + ", ".join(f'["{k}", {sample.get(k, "3")}]' for k in keys) + "]"))
            for ev in re.findall(r'\[\s*"(\w+)"\s*(?:,\s*\[\s*\])?\s*\]\s*call ' + fn, src):
                out.append((ev, "[]"))
            return out
        pilot_ev, drone_ev = events("aicas_fnc_send"), events("isr_fnc_send")
        self.assertGreaterEqual(len({e for e, _ in pilot_ev}), 15)
        self.assertGreaterEqual(len({e for e, _ in drone_ev}), 8)
        ignored = []
        for fn, f, evs in (("aicas_fnc_send", "ai_cas_init.sqf", pilot_ev), ("isr_fnc_send", "ai_cas_isr.sqf", drone_ev)):
            for (ev, _), j in zip(evs, arma_events(fn, f, evs)):
                self.assertEqual(self.h.ask("send " + j), "SENT ok", f"the DLL refused Arma's {ev}: {j}")
                got = json.loads(self.voice.recv(65536))        # what voice/service.py's listener gets
                self.assertEqual(got["ev"], ev)
                self.assertIsInstance(got["data"], dict)
                if got["t"] == "cas_event":
                    p = self.brain.Pilot("Hog 11", "Anvil", 0, coaching=0, variety=False)
                    # as voice/service.py: the check-in waits for Arma's "station" (it carries the time on station);
                    # every other event comes during an attack: a 9-line read back, the jet inbound
                    if ev != "station":
                        p.event("station", {"until": "1420"})
                        p.hear("Hog 11, Anvil, nine-line follows, IP Alpha, heading 270, offset left, 6.2, 2100 feet, "
                               "truck in the open, grid 38T LM 123 456, laser 1688, friendlies south 800, egress north")
                        p.hear("readback correct")
                        if ev == "defend_over":
                            p.event("defending", {"from": "south"})
                    betty = len(p.betty_q)
                    acts = p.event(got["ev"], got["data"])
                    # a reaction is something said, logged or sent, or a cockpit warning queued (low_alt's is)
                    if not any(a in ("say", "log", "send") for a, _ in acts) and len(p.betty_q) == betty:
                        ignored.append(ev)
                else:
                    self.assertIsNotNone(self.isr.event_words(got["ev"], got["data"]), f"the drone has nothing to say for {ev}")
        self.assertEqual(sorted(set(ignored)), [], "Arma events the pilot did nothing with, mid-attack")


if __name__ == "__main__":
    unittest.main()
